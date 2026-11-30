"""清眼独立后端服务。启动：python -m uvicorn main:app --port 8765"""
from __future__ import annotations

import asyncio
import io
import json
import logging
import os
import secrets
import sqlite3
import time
import warnings
from collections import defaultdict, deque
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Literal
from urllib.parse import quote

import httpx
import anyio
from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, Query, Request, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, Response
from fastapi.staticfiles import StaticFiles
from PIL import Image, UnidentifiedImageError
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator
from websockets.asyncio.client import connect

try:
    from .records import DraftInput, DraftUpdate, DraftStore, public_image, review_record, review_markdown
    from .model_config import ModelConfig, ModelConfigStore
    from .agent import install_agent
    from .clinical_knowledge import (
        extract_medical_keywords,
        extract_phenotypes,
        generate_follow_up_suggestions,
        search_curated_references,
    )
    from .consultations import install_consultations
    from .database import Database, digest, hash_password, new_id, now, verify_password
    from .ophthalmology import DISEASE_CARDS, PHENOTYPE_CATALOG
    from .ophthalmology.timeline import build_patient_timelines
    from .reporting import printable_html, printable_pdf
    from .services import ProviderError, Settings, SYSTEM_PROMPT, analyze_images, analyze_risk, answer, answer_stream, send_sms
except ImportError:
    from records import DraftInput, DraftUpdate, DraftStore, public_image, review_record, review_markdown
    from model_config import ModelConfig, ModelConfigStore
    from agent import install_agent
    from clinical_knowledge import (
        extract_medical_keywords,
        extract_phenotypes,
        generate_follow_up_suggestions,
        search_curated_references,
    )
    from consultations import install_consultations
    from database import Database, digest, hash_password, new_id, now, verify_password
    from ophthalmology import DISEASE_CARDS, PHENOTYPE_CATALOG
    from ophthalmology.timeline import build_patient_timelines
    from reporting import printable_html, printable_pdf
    from services import ProviderError, Settings, SYSTEM_PROMPT, analyze_images, analyze_risk, answer, answer_stream, send_sms

logger = logging.getLogger('qingyan')
Image.MAX_IMAGE_PIXELS = 30_000_000


class Register(BaseModel):
    username: str = Field(min_length=3, max_length=32, pattern=r'^[a-zA-Z0-9_]+$')
    password: str = Field(min_length=8, max_length=128)
    name: str = Field(min_length=1, max_length=40)
    phone: str = Field(pattern=r'^1[3-9]\d{9}$')
    role: Literal['patient', 'doctor'] = 'patient'

    @field_validator('name')
    @classmethod
    def nonblank(cls, value):
        if not value.strip():
            raise ValueError('姓名不能为空')
        return value.strip()


class Login(BaseModel):
    username: str = Field(min_length=1, max_length=32)
    password: str = Field(min_length=1, max_length=128)


class Phone(BaseModel):
    phone: str = Field(pattern=r'^1[3-9]\d{9}$')


class SmsLogin(Phone):
    code: str = Field(pattern=r'^\d{6}$')


class Profile(BaseModel):
    model_config = ConfigDict(extra='forbid')
    name: str | None = Field(default=None, min_length=1, max_length=40)
    role: Literal['patient', 'doctor'] | None = None

    @field_validator('name')
    @classmethod
    def strip_name(cls, value):
        if value is None or not value.strip():
            raise ValueError('姓名不能为空')
        return value.strip()

    @model_validator(mode='after')
    def require_changes(self):
        if not self.model_fields_set or any(getattr(self, key) is None for key in self.model_fields_set):
            raise ValueError('请提供至少一个非空修改字段')
        return self


class ConversationCreate(BaseModel):
    title: str = Field(default='新的眼科咨询', min_length=1, max_length=100)


class PatientCase(BaseModel):
    patient_name: str = Field(min_length=1, max_length=50)
    age: int = Field(ge=0, le=120)
    sex: str = Field(min_length=1, max_length=20)
    symptoms: str = Field(min_length=2, max_length=5000)
    history: str = Field(default='', max_length=5000)
    examination: str = Field(default='', max_length=5000)
    image_ids: list[str] = Field(default_factory=list, max_length=8)

    @field_validator('patient_name', 'symptoms', 'sex')
    @classmethod
    def nonblank(cls, value):
        if not value.strip():
            raise ValueError('必填信息不能为空')
        return value.strip()


class ReportCreate(BaseModel):
    supplement: str = Field(default='', max_length=5000)
    disease: str = Field(default='待专业医师评估', max_length=200)


class RiskCreate(BaseModel):
    report_id: str | None = None


class TreatmentCreate(BaseModel):
    question: str = Field(min_length=2, max_length=5000)

    @field_validator('question')
    @classmethod
    def nonblank(cls, value):
        if len(value.strip()) < 2:
            raise ValueError('请输入完整问题')
        return value.strip()


class PhenotypeExtractRequest(BaseModel):
    model_config = ConfigDict(extra='forbid')
    text: str = Field(min_length=1, max_length=5000)

    @field_validator('text')
    @classmethod
    def nonblank(cls, value):
        if not value.strip():
            raise ValueError('请输入待提取文本')
        return value.strip()


class ReferenceSearchRequest(BaseModel):
    model_config = ConfigDict(extra='forbid')
    query: str = Field(min_length=1, max_length=500)
    limit: int = Field(default=4, ge=1, le=8)

    @field_validator('query')
    @classmethod
    def nonblank(cls, value):
        if not value.strip():
            raise ValueError('请输入检索关键词')
        return value.strip()


def public_user(row):
    return {key: row[key] for key in ['id', 'username', 'name', 'phone', 'role']}


def create_app(settings: Settings | None = None):
    settings = settings or Settings.from_env()
    if settings.mode not in {'demo', 'live'}:
        raise ValueError('APP_MODE must be demo or live')
    db = Database(settings.database_path)
    upload_dir = Path(settings.upload_dir)
    upload_dir.mkdir(parents=True, exist_ok=True)
    if settings.mode == 'demo':
        db.seed()

    async def demo_reset_loop():
        while True:
            await asyncio.sleep(settings.demo_reset_interval_seconds)
            old_uploads = db.reset_demo()
            upload_root = upload_dir.resolve()
            for old_path in old_uploads:
                target = Path(old_path).resolve()
                if target.is_relative_to(upload_root) and target.is_file():
                    target.unlink(missing_ok=True)
            logger.info('Configured demo-account reset completed.')

    @asynccontextmanager
    async def lifespan(_app):
        task = None
        if settings.mode == 'demo' and settings.demo_reset_interval_seconds > 0:
            task = asyncio.create_task(demo_reset_loop())
            _app.state.demo_reset_task = task
        try:
            yield
        finally:
            if task is not None:
                task.cancel()
                await asyncio.gather(task, return_exceptions=True)

    app = FastAPI(
        title='清眼智慧眼科辅助诊疗系统', version='1.1.0',
        description='独立 REST 与 WebSocket 接口。演示结果明确标记。', lifespan=lifespan,
    )
    app.state.db = db
    app.state.settings = settings
    models = ModelConfigStore(db, settings)
    app.state.chat_locks = defaultdict(asyncio.Lock)
    app.state.report_locks = defaultdict(asyncio.Lock)
    attempts: dict[str, deque] = defaultdict(deque)
    app.add_middleware(CORSMiddleware, allow_origins=[x.strip() for x in settings.cors_origins.split(',') if x.strip()],
                       allow_origin_regex=r'https?://(localhost|127\.0\.0\.1)(:\d+)?',
                       allow_credentials=False, allow_methods=['GET', 'POST', 'PATCH', 'DELETE', 'OPTIONS'],
                       allow_headers=['Authorization', 'Content-Type'], expose_headers=['Content-Disposition'])

    @app.exception_handler(RequestValidationError)
    async def validation_error(_request, exc):
        fields = ', '.join(dict.fromkeys(str(error['loc'][-1]) for error in exc.errors()))
        return JSONResponse(status_code=422, content={'detail': f'输入格式不正确，请检查：{fields}。'})

    @app.exception_handler(ProviderError)
    async def provider_error(_request, exc):
        return JSONResponse(status_code=502, content={'detail': str(exc)})

    def rate_limit(key: str, limit: int = 10, window: int = 60):
        times = attempts[key]
        cutoff = time.time() - window
        while times and times[0] < cutoff:
            times.popleft()
        if len(times) >= limit:
            raise HTTPException(429, '操作过于频繁，请稍后再试。')
        times.append(time.time())

    def authenticate(token: str):
        if not token or len(token) > 256:
            raise HTTPException(401, '请先登录。')
        row = db.one('SELECT users.* FROM sessions JOIN users ON users.id=sessions.user_id WHERE token_hash=? AND expires_at>?', (digest(token), time.time()))
        if not row:
            raise HTTPException(401, '登录状态已失效，请重新登录。')
        return public_user(row)

    def user(authorization: str | None = Header(default=None)):
        if not authorization or not authorization.startswith('Bearer '):
            raise HTTPException(401, '请先登录。')
        return authenticate(authorization[7:])

    def owned(table: str, resource_id: str, owner_id: str):
        assert table in {'conversations', 'uploads', 'cases', 'reports', 'risk', 'treatments', 'drafts'}
        row = db.one(f'SELECT * FROM {table} WHERE id=? AND owner_id=?', (resource_id, owner_id))
        if not row:
            raise HTTPException(404, '记录不存在或无权访问。')
        return row

    def resource(table: str, resource_id: str, owner_id: str):
        return json.loads(owned(table, resource_id, owner_id)['data'])

    def patient_timelines(owner_id: str, patient_name: str | None = None, limit: int = 5):
        rows = db.all(
            'SELECT data FROM cases WHERE owner_id=? ORDER BY created_at DESC LIMIT 2000',
            (owner_id,),
        )
        return build_patient_timelines(
            [json.loads(row['data']) for row in rows], patient_name=patient_name, limit=limit,
        )

    def image_records(ids: list[str], owner_id: str):
        if len(ids) > 8 or len(set(ids)) != len(ids):
            raise HTTPException(422, '最多关联 8 张不重复图像。')
        return [owned('uploads', image_id, owner_id) for image_id in ids]

    def session_response(row):
        return {'token': db.create_session(row['id'], settings.session_hours), 'user': public_user(row)}

    drafts = DraftStore(db, owned, image_records)
    install_agent(app, db, drafts, models, image_records, settings, user)
    install_consultations(app, db, models, user)

    @app.post('/api/phenotypes/extract')
    def extract_ophthalmic_phenotypes(body: PhenotypeExtractRequest, _account=Depends(user)):
        return {
            'phenotypes': extract_phenotypes(body.text),
            'keywords': extract_medical_keywords(body.text),
        }

    @app.get('/api/ophthalmology/knowledge')
    def ophthalmology_knowledge(category: str | None = Query(default=None, max_length=60), _account=Depends(user)):
        phenotypes = [item for item in PHENOTYPE_CATALOG if not category or item['category'] == category]
        cards = [item for item in DISEASE_CARDS if not category or item['category'] == category]
        return {
            'phenotypes': phenotypes,
            'disease_cards': cards,
            'notice': '知识卡与 HPO 映射用于教育和资料整理，不是个体诊断或处方建议。',
        }

    @app.post('/api/references/search')
    def search_ophthalmic_references(body: ReferenceSearchRequest, _account=Depends(user)):
        knowledge_path = Path(__file__).with_name('agent_knowledge.json')
        return search_curated_references(knowledge_path, body.query, limit=body.limit)

    @app.post('/api/drafts', status_code=201)
    def create_draft(body: DraftInput, account=Depends(user)):
        return drafts.create(body, account['id'])

    @app.get('/api/drafts')
    def list_drafts(account=Depends(user)):
        return drafts.list(account['id'])

    @app.get('/api/drafts/{draft_id}')
    def get_draft(draft_id: str, account=Depends(user)):
        return drafts.get(draft_id, account['id'])

    @app.get('/api/drafts/{draft_id}/history')
    def draft_history(draft_id: str, account=Depends(user)):
        return drafts.history(draft_id, account['id'])

    @app.patch('/api/drafts/{draft_id}')
    def update_draft(draft_id: str, body: DraftUpdate, account=Depends(user)):
        return drafts.update(draft_id, body, account['id'])

    @app.delete('/api/drafts/{draft_id}')
    def delete_draft(draft_id: str, account=Depends(user)):
        owned('drafts', draft_id, account['id'])
        db.execute('DELETE FROM drafts WHERE id=? AND owner_id=?', (draft_id, account['id']))
        return {'message': '草稿已删除。'}

    @app.post('/api/records/review')
    def review_draft(body: DraftInput, account=Depends(user)):
        data, _, linked = drafts.normalize(body.model_dump(), account['id'])
        return review_record(data, linked.get('analysis') if linked else None)

    @app.get('/api/uploads/{image_id}/content')
    def image_content(image_id: str, account=Depends(user)):
        row = owned('uploads', image_id, account['id'])
        target = Path(row['path']).resolve()
        if not target.is_relative_to(upload_dir.resolve()) or not target.is_file():
            raise HTTPException(404, '图像文件不存在。')
        try:
            content = target.read_bytes()
        except OSError:
            raise HTTPException(404, '图像文件暂不可用。')
        return Response(content, media_type='image/jpeg', headers={
            'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff'})

    @app.get('/health')
    @app.get('/api/health')
    def health(authorization: str | None = Header(default=None)):
        active = settings
        if authorization:
            account = user(authorization)
            active = models.effective(account['id'])
        return {'status': 'ok', 'mode': 'live' if active.ai_configured else active.mode, 'ai_configured': active.ai_configured,
                'image_configured': bool(settings.image_api_url), 'voice_configured': bool(settings.realtime_url and settings.ai_api_key),
                'sms_configured': bool(settings.sms_api_url), 'speech_configured': bool(settings.speech_api_url and settings.ai_api_key),
                'risk_configured': bool(settings.risk_api_url)}

    @app.get('/api/settings/model')
    def model_settings(account=Depends(user)):
        return models.public(models.read(account['id']))

    @app.patch('/api/settings/model')
    def save_model_settings(body: ModelConfig, account=Depends(user)):
        return models.save(account['id'], body)

    @app.post('/api/settings/model/test')
    async def test_model_settings(body: ModelConfig, account=Depends(user)):
        rate_limit(f'model-test:{account["id"]}', 6, 60)
        return await models.probe(account['id'], body)

    @app.post('/api/auth/register', status_code=201)
    def register(body: Register, request: Request):
        rate_limit(f'register:{request.client.host}', 8, 300)
        row = {'id': new_id(), **body.model_dump(), 'created_at': now()}
        try:
            db.execute('INSERT INTO users VALUES (?,?,?,?,?,?,?)', (row['id'], row['username'], hash_password(row['password']), row['name'], row['phone'], row['role'], row['created_at']))
        except sqlite3.IntegrityError:
            raise HTTPException(409, '用户名或手机号已注册。')
        return session_response(row)

    @app.post('/api/auth/login')
    def login(body: Login, request: Request):
        rate_limit(f'login:{request.client.host}:{body.username.lower()}', 10, 300)
        row = db.one('SELECT * FROM users WHERE username=?', (body.username,))
        if not row or not verify_password(body.password, row['password_hash']):
            raise HTTPException(401, '账号或密码错误。')
        return session_response(row)

    @app.post('/api/auth/sms')
    async def sms(body: Phone, request: Request):
        rate_limit(f'sms:{request.client.host}', 10, 300)
        if settings.mode != 'demo' and not settings.sms_api_url:
            raise HTTPException(503, '尚未配置真实短信通道，请使用账号密码登录。')
        row = db.one('SELECT * FROM sms_codes WHERE phone=?', (body.phone,))
        if row and time.time() - row['issued_at'] < 60:
            raise HTTPException(429, '验证码已发送，请 60 秒后再试。')
        code = f'{secrets.randbelow(1_000_000):06d}'
        db.execute('INSERT OR REPLACE INTO sms_codes VALUES (?,?,?,?,0)', (body.phone, digest(body.phone + code), time.time() + 300, time.time()))
        if settings.sms_api_url:
            try:
                await send_sms(settings, body.phone, code)
            except ProviderError:
                db.execute('DELETE FROM sms_codes WHERE phone=? AND code_hash=?', (body.phone, digest(body.phone + code)))
                raise
            return {'message': '验证码已发送，5 分钟内有效。'}
        return {'message': '本地演示验证码，5 分钟内有效；未发送真实短信。', 'demo_code': code}

    @app.post('/api/auth/sms/login')
    def sms_login(body: SmsLogin):
        # Consume codes transactionally so concurrent requests cannot reuse one code.
        with db.connection() as conn:
            conn.execute('BEGIN IMMEDIATE')
            row = conn.execute('SELECT * FROM sms_codes WHERE phone=?', (body.phone,)).fetchone()
            valid = row and row['expires_at'] > time.time() and row['attempts'] < 5 and secrets.compare_digest(row['code_hash'], digest(body.phone + body.code))
            if not valid:
                if row:
                    conn.execute('UPDATE sms_codes SET attempts=attempts+1 WHERE phone=?', (body.phone,))
                # Commit the failed attempt before returning an error.
                conn.commit()
                raise HTTPException(400, '验证码错误、已过期或尝试次数过多，请重新获取。')
            account = conn.execute('SELECT * FROM users WHERE phone=?', (body.phone,)).fetchone()
            if not account:
                raise HTTPException(400, '手机号尚未注册，请先注册账号。')
            conn.execute('DELETE FROM sms_codes WHERE phone=?', (body.phone,))
        return session_response(dict(account))

    @app.get('/api/auth/me')
    def me(account=Depends(user)):
        return account

    @app.patch('/api/auth/me')
    def edit_profile(body: Profile, account=Depends(user)):
        changes = body.model_dump(exclude_unset=True)
        # Update only supplied fields, including under concurrent profile requests.
        assignments = ', '.join(f'{key}=?' for key in changes)
        db.execute(f'UPDATE users SET {assignments} WHERE id=?', (*changes.values(), account['id']))
        return public_user(db.one('SELECT * FROM users WHERE id=?', (account['id'],)))

    @app.post('/api/auth/logout')
    def logout(account=Depends(user), authorization: str = Header()):
        db.execute('DELETE FROM sessions WHERE token_hash=?', (digest(authorization[7:]),))
        return {'message': '已退出登录。'}

    @app.get('/api/conversations')
    def conversations(account=Depends(user)):
        return db.all('SELECT id,title,created_at FROM conversations WHERE owner_id=? ORDER BY created_at DESC', (account['id'],))

    @app.post('/api/conversations', status_code=201)
    def create_conversation(body: ConversationCreate, account=Depends(user)):
        data = {'id': new_id(), 'title': body.title, 'created_at': now()}
        db.execute('INSERT INTO conversations VALUES (?,?,?,?)', (data['id'], account['id'], data['title'], data['created_at']))
        return data

    @app.get('/api/conversations/{conversation_id}')
    def conversation_detail(conversation_id: str, account=Depends(user)):
        row = owned('conversations', conversation_id, account['id'])
        messages = db.all('SELECT role,content,created_at,image_ids,mode FROM messages WHERE conversation_id=? ORDER BY id', (conversation_id,))
        for message in messages:
            message['image_ids'] = json.loads(message['image_ids'])
        return {k: row[k] for k in ['id', 'title', 'created_at']} | {'messages': messages}

    @app.delete('/api/conversations/{conversation_id}')
    def delete_conversation(conversation_id: str, account=Depends(user)):
        owned('conversations', conversation_id, account['id'])
        db.execute('DELETE FROM conversations WHERE id=? AND owner_id=?', (conversation_id, account['id']))
        return {'message': '会话已删除。'}

    @app.websocket('/api/ws/chat')
    async def chat(ws: WebSocket, token: str = '', conversation_id: str = ''):
        await ws.accept()
        try:
            account = authenticate(token)
            owned('conversations', conversation_id, account['id'])
        except HTTPException as exc:
            await ws.send_json({'type': 'error', 'message': exc.detail})
            await ws.close(code=4401 if exc.status_code == 401 else 4404)
            return
        incoming = asyncio.Queue(maxsize=8)
        disconnected = asyncio.Event()

        async def receive_messages():
            try:
                while True:
                    frame = await ws.receive()
                    if frame['type'] == 'websocket.disconnect':
                        return
                    raw = frame.get('text')
                    if raw is None or len(raw) > 65536:
                        event = None
                    else:
                        try:
                            event = json.loads(raw)
                        except (json.JSONDecodeError, UnicodeDecodeError):
                            event = None
                    if incoming.full():
                        await ws.close(code=1008, reason='消息发送过于频繁')
                        return
                    incoming.put_nowait(event)
            except (WebSocketDisconnect, RuntimeError):
                pass
            finally:
                disconnected.set()

        async def process_message(event):
            try:
                authenticate(token)
                if not isinstance(event, dict):
                    raise HTTPException(422, '消息必须为有效 JSON 对象。')
                text = event.get('text', '')
                ids = event.get('image_ids', [])
                thinking_enabled = bool(event.get('thinking_enabled', False))
                guided_followups = bool(event.get('guided_followups', False)) or ('thinking_enabled' in event)
                if not isinstance(text, str) or not 1 <= len(text.strip()) <= 5000 or not isinstance(ids, list) or any(not isinstance(item, str) for item in ids):
                    raise HTTPException(422, '请输入 1 至 5000 字的内容，并使用有效的图像列表。')
                image_rows = image_records(ids, account['id'])
                rate_limit(f'chat:{account["id"]}', 30, 60)
                async with app.state.chat_locks[conversation_id]:
                    authenticate(token)
                    owned('conversations', conversation_id, account['id'])
                    history = db.all('SELECT role,content FROM messages WHERE conversation_id=? ORDER BY id', (conversation_id,))
                    current = {'role': 'user', 'content': text.strip()}
                    parts = []
                    active_settings = models.effective(account['id'])
                    stream_kwargs = {'thinking_enabled': thinking_enabled} if thinking_enabled else {}
                    async for part in answer_stream(active_settings, history + [current], image_rows, **stream_kwargs):
                        # Expiry, logout and deletion must stop delivery during the stream.
                        authenticate(token)
                        owned('conversations', conversation_id, account['id'])
                        parts.append(part)
                        await ws.send_json({'type': 'delta', 'text': part})
                    authenticate(token)
                    owned('conversations', conversation_id, account['id'])
                    if disconnected.is_set():
                        return
                    response_mode = 'live' if active_settings.ai_configured else 'demo'
                    full_reply = ''.join(parts)
                    with db.connection() as conn:
                        conn.execute('INSERT INTO messages(conversation_id,role,content,image_ids,created_at,mode) VALUES (?,?,?,?,?,?)', (conversation_id, 'user', text.strip(), json.dumps(ids), now(), response_mode))
                        conn.execute('INSERT INTO messages(conversation_id,role,content,created_at,mode) VALUES (?,?,?,?,?)', (conversation_id, 'assistant', full_reply, now(), response_mode))
                        if not history:
                            conn.execute('UPDATE conversations SET title=? WHERE id=?', (text.strip()[:35], conversation_id))
                    done_payload: dict = {'type': 'done', 'mode': response_mode}
                    if guided_followups:
                        done_payload['follow_up_suggestions'] = generate_follow_up_suggestions(
                            text.strip(),
                            full_reply,
                            bool(ids),
                        )
                        done_payload['phenotypes'] = extract_phenotypes(text.strip())
                    await ws.send_json(done_payload)
            except (HTTPException, ProviderError) as exc:
                await ws.send_json({'type': 'error', 'message': exc.detail if isinstance(exc, HTTPException) else str(exc)})
            except sqlite3.IntegrityError:
                await ws.send_json({'type': 'error', 'message': '会话已删除，回复未保存，请新建会话。'})

        receiver = asyncio.create_task(receive_messages())
        disconnect_waiter = asyncio.create_task(disconnected.wait())
        active = None
        waiting = None
        try:
            while not disconnected.is_set():
                waiting = asyncio.create_task(incoming.get())
                done, _ = await asyncio.wait([waiting, disconnect_waiter], return_when=asyncio.FIRST_COMPLETED)
                if disconnect_waiter in done:
                    break
                active = asyncio.create_task(process_message(waiting.result()))
                done, _ = await asyncio.wait([active, disconnect_waiter], return_when=asyncio.FIRST_COMPLETED)
                if disconnect_waiter in done:
                    break
                await active
        except (WebSocketDisconnect, RuntimeError, asyncio.CancelledError):
            pass
        finally:
            tasks = [task for task in [receiver, disconnect_waiter, active, waiting] if task is not None]
            for task in tasks:
                if not task.done():
                    task.cancel()
            # ASGI cancellation must not interrupt child-task cleanup itself.
            with anyio.CancelScope(shield=True):
                await asyncio.gather(*tasks, return_exceptions=True)

    @app.post('/api/uploads', status_code=201)
    async def upload(file: UploadFile = File(), modality: str = Form(), account=Depends(user)):
        if modality not in {'fundus', 'oct'}:
            raise HTTPException(422, '图像类型必须为 fundus 或 oct。')
        if file.content_type not in {'image/jpeg', 'image/png', 'image/webp'}:
            raise HTTPException(415, '仅支持 JPEG、PNG、WebP 图像。')
        content = await file.read(10 * 1024 * 1024 + 1)
        await file.close()
        if len(content) > 10 * 1024 * 1024:
            raise HTTPException(413, '单张图像不能超过 10 MB。')
        try:
            with warnings.catch_warnings():
                warnings.simplefilter('error', Image.DecompressionBombWarning)
                with Image.open(io.BytesIO(content)) as probe:
                    if probe.format not in {'JPEG', 'PNG', 'WEBP'}:
                        raise ValueError('unsupported format')
                    probe.verify()
                with Image.open(io.BytesIO(content)) as source:
                    width, height = source.size
                    if width < 16 or height < 16:
                        raise ValueError('too small')
                    source.load()
                    # Re-encoding strips EXIF/location metadata and executable trailers.
                    clean = source.convert('RGB')
                    image_id = new_id()
                    target = upload_dir / f'{image_id}.jpg'
                    clean.save(target, format='JPEG', quality=92)
        except (UnidentifiedImageError, OSError, ValueError, Image.DecompressionBombError, Image.DecompressionBombWarning):
            raise HTTPException(422, '图片无法解码、尺寸过小或像素数量过大，请更换图片。')
        name = (file.filename or 'image.jpg').replace('\\', '/').split('/')[-1][:120]
        try:
            db.execute('INSERT INTO uploads VALUES (?,?,?,?,?,?,?,?,?)', (image_id, account['id'], name, modality, width, height, str(target), 'image/jpeg', now(),))
        except Exception:
            target.unlink(missing_ok=True)
            raise
        return {'id': image_id, 'name': name, 'modality': modality, 'width': width, 'height': height}

    @app.post('/api/cases', status_code=201)
    def create_case(body: PatientCase, account=Depends(user)):
        image_records(body.image_ids, account['id'])
        return db.insert_json('cases', account['id'], {**body.model_dump(), 'analysis': None})

    @app.get('/api/cases')
    def cases(account=Depends(user)):
        return db.json_list('cases', account['id'])

    @app.get('/api/timeline')
    def patient_timeline(
        patient_name: str | None = Query(default=None, max_length=50),
        limit: int = Query(default=5, ge=1, le=20),
        account=Depends(user),
    ):
        if patient_name is not None and not patient_name.strip():
            raise HTTPException(422, '患者姓名筛选不能为空。')
        return patient_timelines(account['id'], patient_name, limit)

    @app.get('/api/cases/{case_id}')
    def case_detail(case_id: str, account=Depends(user)):
        case = resource('cases', case_id, account['id'])
        images = image_records(case['image_ids'], account['id'])
        reports = [json.loads(row['data']) for row in db.all(
            'SELECT data FROM reports WHERE case_id=? AND owner_id=? ORDER BY created_at DESC', (case_id, account['id']))]
        review_data = {**case, 'age_text': str(case['age']), 'supplement': ''}
        timeline_data = patient_timelines(account['id'], case.get('patient_name'), 1)
        timeline = next((item for item in timeline_data['patients'] if item['patient_name'] == case.get('patient_name')), None)
        return {**case, 'images': [public_image(image) for image in images], 'reports': reports,
                'review': review_record(review_data, case.get('analysis')), 'timeline': timeline,
                'timeline_notice': timeline_data['notice']}

    @app.get('/api/cases/{case_id}/history')
    def case_history(case_id: str, account=Depends(user)):
        resource('cases', case_id, account['id'])
        rows = db.all(
            'SELECT data FROM reports WHERE case_id=? AND owner_id=? ORDER BY created_at,id',
            (case_id, account['id']),
        )
        snapshots = []
        previous = None
        field_labels = {
            'age': '年龄', 'age_text': '年龄', 'sex': '性别', 'symptoms': '主诉', 'present_illness': '现病史',
            'history': '既往史', 'allergy_medication_history': '过敏与用药史', 'examination': '眼科专科检查',
            'auxiliary_examination': '辅助检查', 'disease': '评估方向', 'supplement': '补充问诊',
            'treatment_medical_orders': '治疗医嘱', 'follow_up_plan': '随访计划',
        }
        for row in rows:
            report = json.loads(row['data'])
            snapshot = report.get('case_snapshot')
            changes = []
            if isinstance(snapshot, dict) and isinstance(previous, dict):
                for field, label in field_labels.items():
                    if previous.get(field) != snapshot.get(field):
                        changes.append({
                            'field': field, 'label': label,
                            'before': previous.get(field), 'after': snapshot.get(field),
                        })
                before_sections, after_sections = previous.get('sections', {}), snapshot.get('sections', {})
                if isinstance(before_sections, dict) and isinstance(after_sections, dict):
                    for section in sorted(set(before_sections) | set(after_sections)):
                        if before_sections.get(section) != after_sections.get(section):
                            changes.append({
                                'field': f'sections.{section}', 'label': section,
                                'before': before_sections.get(section), 'after': after_sections.get(section),
                            })
            snapshots.append({
                'report_id': report.get('id'), 'title': report.get('title'),
                'created_at': report.get('created_at'), 'mode': report.get('mode'),
                'snapshot_available': isinstance(snapshot, dict), 'snapshot': snapshot,
                'changes_from_previous': changes,
            })
            if isinstance(snapshot, dict):
                previous = snapshot
        return {'case_id': case_id, 'versions': snapshots}

    @app.post('/api/cases/{case_id}/analyze')
    async def analyze(case_id: str, account=Depends(user)):
        case = resource('cases', case_id, account['id'])
        result = await analyze_images(settings, case, image_records(case['image_ids'], account['id']))
        db.execute('UPDATE cases SET data=? WHERE id=? AND owner_id=?', (json.dumps({**case, 'analysis': result}, ensure_ascii=False), case_id, account['id']))
        return result

    @app.post('/api/cases/{case_id}/report', status_code=201)
    async def generate_report(case_id: str, body: ReportCreate, account=Depends(user)):
        async with app.state.report_locks[case_id]:
            return await create_report_once(case_id, body, account)

    async def create_report_once(case_id, body, account):
        settings = models.effective(account['id'])
        case = resource('cases', case_id, account['id'])
        analysis = case.get('analysis')
        if case['image_ids'] and not analysis:
            raise HTTPException(409, '关联图像尚未分析，请先完成图像分析。')
        mode = 'live' if settings.ai_configured and (not analysis or analysis.get('mode') == 'live') else 'demo'
        if settings.mode == 'live' and not settings.ai_configured:
            raise HTTPException(503, '尚未配置 AI 服务，无法生成分析报告。')
        fingerprint = digest(json.dumps({'schema_version': 2, 'case': case, 'request': body.model_dump(), 'mode': mode,
                                         'model': settings.ai_model, 'provider': settings.ai_base_url}, ensure_ascii=False, sort_keys=True))
        for row in db.all('SELECT data FROM reports WHERE case_id=? AND owner_id=?', (case_id, account['id'])):
            existing = json.loads(row['data'])
            if existing.get('input_fingerprint') == fingerprint:
                return existing
        summary = '本报告汇总已提交资料；演示模式未执行医学诊断，不提供处方。'
        if settings.ai_configured:
            summary = await answer(settings, [{'role': 'user', 'content': '请根据下列资料整理辅助问诊摘要、信息缺口及建议进一步确认的问题，不确诊、不编造检查。若包含演示图像分类，应明确忽略其医学意义。\n' + json.dumps({**case, **body.model_dump()}, ensure_ascii=False)}])
        review = review_record({**case, 'age_text': str(case['age']), **body.model_dump()}, analysis,
                               text_mode='live' if settings.ai_configured else 'demo')
        markdown = (f'# 清眼辅助问诊报告\n\n**{"演示结果 · 非真实诊断" if mode == "demo" else "AI 辅助参考 · 需专业医师复核"}**\n\n'
                    f'## 患者资料\n\n姓名：{case["patient_name"]}\n\n年龄：{case["age"]}\n\n性别：{case["sex"]}\n\n'
                    f'## 主诉与病史\n\n{case["symptoms"]}\n\n病史：{case["history"] or "未提供"}\n\n检查：{case["examination"] or "未提供"}\n\n'
                    f'## 补充问诊\n\n{body.supplement or "未补充"}\n\n关注疾病（用户选择，非诊断）：{body.disease}\n\n'
                    f'## 图像分析\n\n{analysis["summary"] if analysis else "未关联图像，未进行图像分析。"}\n\n'
                    f'## 辅助摘要\n\n{summary}\n\n' + review_markdown(review) + f'生成时间：{now()}\n')
        return db.insert_json('reports', account['id'], {'case_id': case_id, 'input_fingerprint': fingerprint,
            'schema_version': 2, 'supplement': body.supplement, 'disease': body.disease, 'review': review,
            'case_snapshot': {**case, **body.model_dump()},
            'title': f'{case["patient_name"]} · 辅助问诊报告', 'patient_name': case['patient_name'], 'mode': mode,
            'summary': summary, 'markdown': markdown}, case_id)

    @app.get('/api/reports')
    def reports(account=Depends(user)):
        return db.json_list('reports', account['id'])

    @app.get('/api/reports/{report_id}')
    def report_detail(report_id: str, account=Depends(user)):
        return resource('reports', report_id, account['id'])

    @app.delete('/api/reports/{report_id}')
    def delete_report(report_id: str, account=Depends(user)):
        owned('reports', report_id, account['id'])
        db.execute('DELETE FROM reports WHERE id=? AND owner_id=?', (report_id, account['id']))
        return {'message': '报告已删除。'}

    @app.get('/api/reports/{report_id}/export')
    def export_report(report_id: str, format: Literal['markdown', 'html', 'pdf'] = 'markdown', account=Depends(user)):
        report = resource('reports', report_id, account['id'])
        if format == 'markdown':
            content, mime, extension = report['markdown'], 'text/markdown; charset=utf-8', 'md'
        elif format == 'html':
            content = printable_html(report['markdown'], report.get('title', '清眼眼科资料整理报告'))
            mime, extension = 'text/html; charset=utf-8', 'html'
        else:
            content = printable_pdf(report['markdown'], report.get('title', '清眼眼科资料整理报告'))
            mime, extension = 'application/pdf', 'pdf'
        filename = quote(f'清眼报告_{report_id[:8]}.{extension}')
        return Response(content, media_type=mime, headers={'Content-Disposition': f"attachment; filename*=UTF-8''{filename}", 'X-Content-Type-Options': 'nosniff', 'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'"})

    @app.get('/api/risk')
    def risks(account=Depends(user)):
        return db.json_list('risk', account['id'])

    @app.post('/api/risk', status_code=201)
    async def risk(body: RiskCreate, account=Depends(user)):
        report = resource('reports', body.report_id, account['id']) if body.report_id else None
        case = resource('cases', report['case_id'], account['id']) if report else None
        analysis = (case.get('analysis') or {}) if case else {}
        has_real_risk = analysis.get('mode') == 'live' and isinstance(analysis.get('risk'), dict)
        if settings.risk_api_url or has_real_risk:
            if not report or not case:
                raise HTTPException(422, '请先选择一份诊疗报告，以其病例资料进行风险分析。')
            result = await analyze_risk(settings, case, report, image_records(case['image_ids'], account['id']))
            return db.insert_json('risk', account['id'], {'report_id': body.report_id, **result})
        if settings.mode != 'demo':
            raise HTTPException(503, '尚未配置 RISK_API_URL，且所选报告没有真实风险模型结果。')
        return db.insert_json('risk', account['id'], {'report_id': body.report_id, 'mode': 'demo',
            'summary': '眼观全身展示样例。未进行系统性疾病风险预测，以下状态不表示疾病概率。' + ('已关联所选报告。' if report else ''),
            'items': [{'name': name, 'level': '待评估', 'description': '演示项目，需由专业模型及临床资料评估。'} for name in ['心血管健康', '代谢健康', '肾脏健康', '神经系统健康']]})

    @app.get('/api/treatments')
    def treatments(account=Depends(user)):
        return db.json_list('treatments', account['id'])

    @app.post('/api/treatments', status_code=201)
    async def treatment(body: TreatmentCreate, account=Depends(user)):
        settings = models.effective(account['id'])
        rate_limit(f'treatment:{account["id"]}', 15, 60)
        if settings.ai_configured:
            result = await answer(settings, [{'role': 'user', 'content': '请提供眼科健康咨询资料，不开处方、不提供个体剂量，并说明需专业医师判断的部分。问题：' + body.question}])
            mode = 'live'
        elif settings.mode == 'demo':
            result = f'【演示模式】已记录咨询：{body.question}\n\n治疗方案需要结合明确诊断、检查结果和个人病史由专业医师确定。本地演示仅展示查询及历史保存流程，不生成药物处方。请补充已有检查结果与希望了解的问题；配置 AI 服务后可获取辅助资料整理。'
            mode = 'demo'
        else:
            raise HTTPException(503, '尚未配置 AI 服务。')
        return db.insert_json('treatments', account['id'], {'question': body.question, 'answer': result, 'mode': mode})

    @app.post('/api/speech/transcribe')
    async def transcribe(file: UploadFile = File(), account=Depends(user)):
        if not settings.speech_api_url or not settings.ai_api_key:
            raise HTTPException(503, '尚未配置语音转写服务，请在服务端设置 SPEECH_API_URL 和 AI_API_KEY。')
        content = await file.read(15 * 1024 * 1024 + 1)
        await file.close()
        if not content or len(content) > 15 * 1024 * 1024:
            raise HTTPException(413, '音频为空或超过 15 MB。')
        try:
            async with httpx.AsyncClient(timeout=60) as client:
                response = await client.post(settings.speech_api_url, headers={'Authorization': f'Bearer {settings.ai_api_key}'},
                    data={'model': settings.speech_model} if settings.speech_model else {},
                    files={'file': ('recording.wav', content, file.content_type or 'audio/wav')})
                response.raise_for_status()
                result = response.json()
            if not isinstance(result, dict) or not isinstance(result.get('text'), str) or not result['text'].strip():
                raise ProviderError('未识别到语音文字，请重新录制。')
            return {'text': result['text']}
        except (httpx.HTTPError, ValueError) as exc:
            raise ProviderError('语音转写服务调用失败，请检查配置或稍后重试。') from exc

    @app.websocket('/api/ws/voice')
    async def voice(ws: WebSocket, token: str = ''):
        await ws.accept()
        try:
            authenticate(token)
        except HTTPException as exc:
            await ws.send_json({'type': 'error', 'error': {'message': exc.detail}})
            await ws.close(code=4401)
            return
        if not settings.realtime_url or not settings.ai_api_key:
            await ws.send_json({'type': 'error', 'error': {'message': '请在服务端配置实时语音服务 QWEN_REALTIME_URL 与 AI_API_KEY。'}})
            await ws.close(code=1013)
            return
        tasks = []
        try:
            async with connect(settings.realtime_url, additional_headers={'Authorization': f'Bearer {settings.ai_api_key}'},
                               max_size=4 * 1024 * 1024, open_timeout=15, ping_interval=20) as upstream:
                await upstream.send(json.dumps({'type': 'session.update', 'session': {
                    'modalities': ['text', 'audio'], 'voice': settings.voice,
                    'input_audio_format': 'pcm16', 'output_audio_format': 'pcm16',
                    'input_audio_transcription': {'model': 'gummy-realtime-v1'},
                    'turn_detection': {'type': 'server_vad'}, 'instructions': SYSTEM_PROMPT}}))
                async def client_to_provider():
                    while True:
                        message = await ws.receive_text()
                        authenticate(token)
                        if len(message) > 512 * 1024:
                            raise ProviderError('单次音频数据过大。')
                        event = json.loads(message)
                        if event.get('type') not in {'input_audio_buffer.append', 'input_audio_buffer.commit', 'input_audio_buffer.clear', 'response.cancel', 'response.create', 'session.update', 'conversation.item.create'}:
                            continue
                        await upstream.send(message)
                async def provider_to_client():
                    async for message in upstream:
                        if isinstance(message, str):
                            await ws.send_text(message)
                tasks = [asyncio.create_task(client_to_provider()), asyncio.create_task(provider_to_client())]
                done, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                for task in pending:
                    task.cancel()
                await asyncio.gather(*pending, return_exceptions=True)
                for task in done:
                    task.result()
        except WebSocketDisconnect:
            pass
        except Exception:
            try:
                await ws.send_json({'type': 'error', 'error': {'message': '实时语音连接已中断，请检查服务配置和网络后重新连接。'}})
            except Exception:
                pass
        finally:
            for task in tasks:
                if not task.done():
                    task.cancel()
            if tasks:
                await asyncio.gather(*tasks, return_exceptions=True)
            try:
                await ws.close()
            except RuntimeError:
                pass

    static_dir = Path(os.getenv('STATIC_DIR', str(Path(__file__).with_name('static'))).strip()).resolve()
    if (static_dir / 'index.html').is_file():
        app.mount('/', StaticFiles(directory=str(static_dir), html=True), name='web')

    return app


app = create_app()

if __name__ == '__main__':
    import uvicorn
    uvicorn.run(app, host=os.getenv('HOST', '127.0.0.1'), port=int(os.getenv('PORT', '8765')))
