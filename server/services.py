"""Provider adapters. Provider failure is never silently replaced with mock output."""
from __future__ import annotations

import asyncio
import base64
import binascii
import io
import json
import os
from dataclasses import dataclass
from pathlib import Path

import httpx
from PIL import Image, UnidentifiedImageError
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent
load_dotenv(ROOT / '.env')


@dataclass
class Settings:
    mode: str = 'demo'
    database_path: str = str(ROOT / 'data' / 'qingyan.sqlite3')
    upload_dir: str = str(ROOT / 'data' / 'uploads')
    session_hours: int = 24
    demo_reset_interval_seconds: int = 0
    ai_base_url: str = ''
    ai_api_key: str = ''
    ai_model: str = ''
    image_api_url: str = ''
    image_api_key: str = ''
    risk_api_url: str = ''
    risk_api_key: str = ''
    speech_api_url: str = ''
    speech_model: str = ''
    sms_api_url: str = ''
    sms_api_key: str = ''
    realtime_url: str = ''
    voice: str = 'Cherry'
    cors_origins: str = ''

    @classmethod
    def from_env(cls):
        def local_path(name, default):
            value = Path(os.getenv(name, default))
            return str(value if value.is_absolute() else ROOT / value)
        return cls(mode=os.getenv('APP_MODE', 'demo'),
                   database_path=local_path('DATABASE_PATH', 'data/qingyan.sqlite3'),
                   upload_dir=local_path('UPLOAD_DIR', 'data/uploads'),
                   session_hours=int(os.getenv('SESSION_HOURS', '24')),
                   demo_reset_interval_seconds=max(0, int(os.getenv('DEMO_RESET_INTERVAL_SECONDS', '0'))),
                   ai_base_url=os.getenv('AI_BASE_URL', '').rstrip('/'),
                   ai_api_key=os.getenv('AI_API_KEY', ''), ai_model=os.getenv('AI_MODEL', ''),
                   image_api_url=os.getenv('IMAGE_API_URL', ''), image_api_key=os.getenv('IMAGE_API_KEY', ''),
                   risk_api_url=os.getenv('RISK_API_URL', ''), risk_api_key=os.getenv('RISK_API_KEY', ''),
                   speech_api_url=os.getenv('SPEECH_API_URL', ''), speech_model=os.getenv('SPEECH_MODEL', ''),
                   sms_api_url=os.getenv('SMS_API_URL', ''), sms_api_key=os.getenv('SMS_API_KEY', ''),
                   realtime_url=os.getenv('QWEN_REALTIME_URL', ''), voice=os.getenv('QWEN_VOICE', 'Cherry'),
                   cors_origins=os.getenv('CORS_ORIGINS', ''))

    @property
    def ai_configured(self):
        return bool(self.ai_base_url and self.ai_model)


async def send_sms(settings: Settings, phone: str, code: str):
    """Generic SMS gateway contract: POST JSON, any HTTP 2xx means accepted."""
    headers = {'Authorization': f'Bearer {settings.sms_api_key}'} if settings.sms_api_key else {}
    try:
        async with httpx.AsyncClient(timeout=15) as client:
            response = await client.post(settings.sms_api_url, headers=headers,
                                         json={'phone': phone, 'code': code, 'expires_in': 300})
            response.raise_for_status()
    except httpx.HTTPError as exc:
        raise ProviderError('短信服务发送失败，请稍后重试或使用密码登录。') from exc


class ProviderError(Exception):
    pass


def strict_json(payload):
    def invalid_constant(value):
        raise ValueError(f'Invalid JSON constant: {value}')
    return json.loads(payload, parse_constant=invalid_constant)


def validate_segmentation(segmentation):
    if not isinstance(segmentation, dict) or not all(isinstance(segmentation.get(key), str) for key in ['status', 'description']):
        raise ProviderError('图像分割结果需要 status 和 description 文本。')
    result = {key: segmentation[key] for key in ['status', 'description']}
    mask = segmentation.get('mask_base64')
    if mask is not None:
        if not isinstance(mask, str) or len(mask) > 7 * 1024 * 1024:
            raise ProviderError('分割掩膜必须为不超过 5 MB 的纯 Base64 PNG。')
        try:
            content = base64.b64decode(mask, validate=True)
            if len(content) > 5 * 1024 * 1024 or not content.startswith(b'\x89PNG\r\n\x1a\n'):
                raise ValueError('invalid PNG')
            with Image.open(io.BytesIO(content)) as image:
                if image.format != 'PNG' or image.width * image.height > 30_000_000:
                    raise ValueError('invalid dimensions')
                image.verify()
            with Image.open(io.BytesIO(content)) as image:
                image.load()
            result['mask_base64'] = mask
        except (binascii.Error, ValueError, OSError, UnidentifiedImageError, Image.DecompressionBombError):
            raise ProviderError('分割掩膜不是有效的 PNG 图片或超过大小限制。')
    return result


SYSTEM_PROMPT = ('你是清眼系统的眼科健康资料整理助手。使用简洁中文回答，先澄清症状和必要的检查资料。'
                 '不能确诊、不能开处方，不编造检查结果或统计概率；说明信息不充分之处。'
                 '如用户描述突发视力丧失、眼外伤等严重情况，应提醒尽快寻求线下专业医疗评估。'
                 '图像仅在确实收到图像且模型具备视觉能力时才讨论可见内容。')


async def answer_stream(
    settings: Settings,
    messages: list[dict],
    images: list[dict] | None = None,
    thinking_enabled: bool = False,
):
    if not settings.ai_configured:
        if settings.mode != 'demo':
            raise ProviderError('尚未配置 AI 服务，请在服务端配置后重试。')
        try:
            from .clinical_knowledge import extract_phenotypes
        except ImportError:
            from clinical_knowledge import extract_phenotypes
        text = messages[-1]['content']
        turns = sum(1 for item in messages if item['role'] == 'user')
        phenotypes = extract_phenotypes(text)
        prefix = ''
        if thinking_enabled:
            pheno_desc = (
                '、'.join(f"{p['label']}({p['hpo_id']})" for p in phenotypes[:3])
                if phenotypes else '暂无典型标准表型词，需补充眼别与起病时间'
            )
            prefix = (
                '<thinking>\n'
                f'1. 解析主诉与对话轮次（第 {turns} 轮），识别标准眼科表型：{pheno_desc}。\n'
                '2. 检查信息缺口：核对单/双眼别、持续时长、视力/眼压变化及既往慢病史。\n'
                '3. 合规约束：本地演示模式仅整理问诊要点与追问方向，不下临床确诊或开具处方。\n'
                '</thinking>\n\n'
            )
        pheno_line = (
            '\n\n已匹配眼科参考表型：' + '、'.join(f"{p['label']}（{p['hpo_id']}）" for p in phenotypes[:4]) + '。'
            if phenotypes else ''
        )
        reply = (f'{prefix}【演示模式 · 第 {turns} 轮】\n\n已记录：{text[:500]}{pheno_line}\n\n'
                 '为了完整整理问诊资料，请补充以下信息：\n'
                 '1. 不适从什么时候开始，涉及左眼、右眼还是双眼？\n'
                 '2. 是否伴随视力变化、疼痛、分泌物或外伤？\n'
                 '3. 是否已有眼科检查结果或既往病史？\n\n'
                 '本地演示仅展示多轮问诊、流式回复和记录保存流程，未调用医学模型，不生成疾病结论。')
        if images:
            reply += f'\n\n已关联 {len(images)} 张图像；演示模式不会将图像识别为实际疾病。'
        for index in range(0, len(reply), 14):
            await asyncio.sleep(0.012)
            yield reply[index:index + 14]
        return
    payload_messages = [{'role': 'system', 'content': SYSTEM_PROMPT}] + messages[-40:]
    if images:
        payload_messages[-1] = {'role': 'user', 'content': [{'type': 'text', 'text': messages[-1]['content']}] + [
            {'type': 'image_url', 'image_url': {'url': f"data:{image['mime']};base64,{base64.b64encode(Path(image['path']).read_bytes()).decode()}"}}
            for image in images]}
    finished = False
    emitted = False
    thinking_open = False
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(60, connect=10)) as client:
            async with client.stream('POST', settings.ai_base_url + '/chat/completions',
                                     headers={'Authorization': f'Bearer {settings.ai_api_key}'} if settings.ai_api_key else {},
                                     json={'model': settings.ai_model, 'messages': payload_messages, 'stream': True}) as response:
                if response.status_code >= 400:
                    raise ProviderError(f'AI 服务返回错误（HTTP {response.status_code}），请检查服务端配置。')
                async for line in response.aiter_lines():
                    if not line.startswith('data:'):
                        continue
                    body = line[5:].strip()
                    if body == '[DONE]':
                        finished = True
                        break
                    try:
                        event = strict_json(body)
                        if event.get('error'):
                            raise ProviderError('AI 服务拒绝了请求，请检查模型与账户配置。')
                        for choice in event.get('choices', []):
                            if choice.get('finish_reason'):
                                finished = True
                            delta = choice.get('delta', {})
                            reasoning_part = delta.get('reasoning_content')
                            if thinking_enabled and isinstance(reasoning_part, str) and reasoning_part:
                                if not thinking_open:
                                    thinking_open = True
                                    emitted = True
                                    yield '<thinking>\n'
                                emitted = True
                                yield reasoning_part
                            part = delta.get('content')
                            if isinstance(part, str) and part:
                                if thinking_open:
                                    thinking_open = False
                                    yield '\n</thinking>\n\n'
                                emitted = True
                                yield part
                    except (ValueError, TypeError, AttributeError) as exc:
                        raise ProviderError('AI 服务流式响应格式不兼容。') from exc
        if thinking_open:
            yield '\n</thinking>\n\n'
        if not emitted or not finished:
            raise ProviderError('AI 回复未完整返回，请重试。')
    except httpx.HTTPError as exc:
        raise ProviderError('AI 服务连接失败或超时，请检查网络和服务端配置。') from exc


async def answer(settings: Settings, messages: list[dict], images=None) -> str:
    return ''.join([part async for part in answer_stream(settings, messages, images)])


async def analyze_images(settings: Settings, case: dict, uploads: list[dict]):
    if not uploads:
        raise ProviderError('请先上传并关联至少一张眼底或 OCT 图像。')
    if not settings.image_api_url:
        if settings.mode != 'demo':
            raise ProviderError('尚未配置图像分析服务。')
        low = any(item['width'] < 256 or item['height'] < 256 for item in uploads)
        return {'mode': 'demo', 'quality': '图像尺寸偏小，建议重新上传' if low else '已通过格式和尺寸检查；未进行医学质量评估',
                'classification': [{'label': '演示类别 A（样例）', 'score': 0.68}, {'label': '演示类别 B（样例）', 'score': 0.22}],
                'segmentation': {'status': 'not_performed', 'description': '未执行病灶分割；接入真实图像服务后显示分割结果。'},
                'summary': f'已接收 {len(uploads)} 张图像。分类概率为界面样例，与上传图像的医学内容无关。'}
    data = {'patient': {k: case.get(k) for k in ['age', 'sex', 'symptoms', 'history', 'examination']},
            'images': [{'modality': item['modality'], 'mime': item['mime'], 'base64': base64.b64encode(Path(item['path']).read_bytes()).decode()} for item in uploads]}
    try:
        headers = {'Authorization': f'Bearer {settings.image_api_key}'} if settings.image_api_key else {}
        async with httpx.AsyncClient(timeout=90) as client:
            response = await client.post(settings.image_api_url, json=data, headers=headers)
            response.raise_for_status()
            result = strict_json(response.content)
        if not isinstance(result, dict) or not all(k in result for k in ['quality', 'classification', 'segmentation', 'summary']):
            raise ProviderError('图像服务响应缺少 quality、classification、segmentation 或 summary。')
        if not isinstance(result['classification'], list) or not isinstance(result['segmentation'], dict):
            raise ProviderError('图像服务结果格式不兼容。')
        if not isinstance(result['quality'], str) or not isinstance(result['summary'], str):
            raise ProviderError('图像服务质量说明和摘要必须为文本。')
        for item in result['classification']:
            if not isinstance(item, dict) or not isinstance(item.get('label'), str) or not isinstance(item.get('score'), (int, float)) or not 0 <= item['score'] <= 1:
                raise ProviderError('图像分类结果需要 label 和 0 至 1 范围内的 score。')
        segmentation = validate_segmentation(result['segmentation'])
        validated = {key: result[key] for key in ['quality', 'classification', 'summary']}
        if 'risk' in result:
            validated['risk'] = validate_risk_result(result['risk'])
        return {**validated, 'segmentation': segmentation, 'mode': 'live'}
    except (httpx.HTTPError, ValueError) as exc:
        raise ProviderError('图像分析服务调用失败，请检查服务端配置或稍后重试。') from exc


def validate_risk_result(result):
    if not isinstance(result, dict) or not isinstance(result.get('summary'), str) or not isinstance(result.get('items'), list):
        raise ProviderError('全身风险服务需要返回 summary 文本和 items 列表。')
    if not result['items'] or len(result['items']) > 50:
        raise ProviderError('全身风险服务应返回 1 至 50 个风险项目。')
    for item in result['items']:
        if not isinstance(item, dict) or not all(isinstance(item.get(key), str) for key in ['name', 'level', 'description']):
            raise ProviderError('每个风险项目需要 name、level、description 文本。')
    return {'summary': result['summary'], 'items': result['items'], 'mode': 'live'}


async def analyze_risk(settings: Settings, case: dict, report: dict, uploads: list[dict]):
    """Dedicated risk model output only; a general LLM cannot invent risk scores."""
    analysis = case.get('analysis') or {}
    if analysis.get('mode') == 'live' and isinstance(analysis.get('risk'), dict):
        return validate_risk_result(analysis['risk'])
    if not settings.risk_api_url:
        raise ProviderError('尚未配置全身风险模型，且当前图像分析未返回真实风险数据。')
    payload = {'patient': {key: case.get(key) for key in ['age', 'sex', 'symptoms', 'history', 'examination']},
               'image_analysis': analysis if analysis.get('mode') == 'live' else None,
               'images': [{'modality': item['modality'], 'mime': item['mime'], 'base64': base64.b64encode(Path(item['path']).read_bytes()).decode()} for item in uploads]}
    headers = {'Authorization': f'Bearer {settings.risk_api_key}'} if settings.risk_api_key else {}
    try:
        async with httpx.AsyncClient(timeout=90) as client:
            response = await client.post(settings.risk_api_url, json=payload, headers=headers)
            response.raise_for_status()
            return validate_risk_result(strict_json(response.content))
    except (httpx.HTTPError, ValueError) as exc:
        raise ProviderError('全身风险模型调用失败，请检查配置或稍后重试。') from exc
