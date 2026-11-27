"""Multi-role voice consultation transcript summarization & persistence.

Supports three speaker roles (doctor / patient / family-companion) with third-party
addition & dissent detection, medical keyword highlighting, structured summary
(discussion, conclusions, to_do_items), and one-click conversion to 10-section EMR draft.
"""
from __future__ import annotations

import json
import re
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

try:
    from .clinical_knowledge import extract_medical_keywords, extract_phenotypes
    from .database import new_id, now
    from .services import ProviderError, answer, strict_json
except ImportError:
    from clinical_knowledge import extract_medical_keywords, extract_phenotypes
    from database import new_id, now
    from services import ProviderError, answer, strict_json

ROLE_LABELS = {
    'doctor': '医生',
    'patient': '患者',
    'family': '家属/陪诊',
    'other': '其他角色',
}

SUMMARY_LABELS = {
    'discussion': '讨论要点',
    'conclusions': '初步结论与待核实项',
    'to_do_items': '待办事项',
}

_DISSENT_RE = re.compile(
    r'不对|不是这样|记错了|其实不是|没那么久|早就有了|并不是|说反了|没有按时|偷偷停了|漏滴|反对|不同意|顾虑|担心手术|不想打针'
)


class TranscriptSegmentInput(BaseModel):
    model_config = ConfigDict(extra='forbid')
    speaker: str | int = Field(default='patient')
    role: Literal['doctor', 'patient', 'family', 'other'] | None = None
    text: str = Field(min_length=1, max_length=2000)
    begin_ms: int = Field(default=0, ge=0, le=7_200_000)
    end_ms: int = Field(default=0, ge=0, le=7_200_000)

    @field_validator('text')
    @classmethod
    def strip_text(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError('转写内容不能为空')
        return cleaned


class ConsultationPatientContext(BaseModel):
    model_config = ConfigDict(extra='forbid')
    patient_name: str = Field(default='', max_length=50)
    age_text: str = Field(default='', max_length=20)
    sex: str = Field(default='未知', max_length=20)
    chief_complaint: str = Field(default='', max_length=500)


class ConsultationSummaryCreate(BaseModel):
    model_config = ConfigDict(extra='forbid')
    title: str = Field(default='', max_length=120)
    patient: ConsultationPatientContext = Field(default_factory=ConsultationPatientContext)
    segments: list[TranscriptSegmentInput] = Field(default_factory=list, max_length=200)
    transcript_text: str = Field(default='', max_length=20000)

    @model_validator(mode='after')
    def require_material(self):
        if not self.segments and len(self.transcript_text.strip()) < 4:
            raise ValueError('请提供至少一条问诊对话分段或不少于 4 个字的转写文本')
        return self


def _infer_role(speaker_raw: str | int, explicit_role: str | None, text: str) -> str:
    if explicit_role in ROLE_LABELS:
        return explicit_role
    s = str(speaker_raw).strip().lower()
    if s in ('doctor', '医生', '医师', '大夫', '1', 'spk1', 'speaker_1'):
        return 'doctor'
    if s in ('family', '家属', '陪诊', '老伴', '女儿', '儿子', '母亲', '父亲', '3', 'spk3', 'speaker_3'):
        return 'family'
    if s in ('patient', '患者', '病人', '本人', '2', 'spk2', 'speaker_2'):
        return 'patient'
    if re.search(r'我是他|我是她|老伴|陪他|陪她|我妈|我爸|他记错了|她记错了', text):
        return 'family'
    if re.search(r'请问|哪只眼|做过什么检查|先查个|裂隙灯|散瞳|建议复查', text):
        return 'doctor'
    return 'patient'


def _parse_plain_transcript(raw_text: str) -> list[dict]:
    segments: list[dict] = []
    for idx, line in enumerate(raw_text.splitlines()):
        stripped = line.strip()
        if not stripped:
            continue
        m = re.match(r'^[\[【]?(医生|医师|患者|病人|家属|陪诊|老伴|女儿|儿子|角色\s*\d+|说话人\s*\d+)[\]】]?[：:]\s*(.+)$', stripped)
        if m:
            speaker_tag, body = m.group(1), m.group(2).strip()
            role = _infer_role(speaker_tag, None, body)
        else:
            speaker_tag, body = f'片段{idx + 1}', stripped
            role = _infer_role(speaker_tag, None, body)
        if body:
            segments.append({
                'seq': len(segments) + 1,
                'speaker': speaker_tag,
                'role': role,
                'role_label': ROLE_LABELS[role],
                'text': body,
                'begin_ms': idx * 4000,
                'end_ms': (idx + 1) * 4000,
                'has_dissent': bool(_DISSENT_RE.search(body)),
            })
    return segments


def normalize_segments(body: ConsultationSummaryCreate) -> list[dict]:
    if body.segments:
        normalized = []
        for idx, seg in enumerate(body.segments):
            role = _infer_role(seg.speaker, seg.role, seg.text)
            normalized.append({
                'seq': idx + 1,
                'speaker': str(seg.speaker),
                'role': role,
                'role_label': ROLE_LABELS[role],
                'text': seg.text,
                'begin_ms': seg.begin_ms,
                'end_ms': max(seg.end_ms, seg.begin_ms),
                'has_dissent': bool(_DISSENT_RE.search(seg.text)),
            })
        return normalized
    return _parse_plain_transcript(body.transcript_text)


def _build_suggested_draft(patient: ConsultationPatientContext, segments: list[dict], phenotypes: list[dict], dissent_notes: list[str], todos: list[str]) -> dict:
    patient_lines = [s['text'] for s in segments if s['role'] == 'patient']
    family_lines = [s['text'] for s in segments if s['role'] == 'family']
    doctor_lines = [s['text'] for s in segments if s['role'] == 'doctor']
    full_text = '\n'.join(s['text'] for s in segments)

    chief = patient.chief_complaint.strip()
    if not chief:
        if phenotypes:
            chief = '、'.join(p['label'] for p in phenotypes[:2]) + '（来自问诊录音整理，待核实持续时间与眼别）'
        elif patient_lines:
            chief = patient_lines[0][:120]
        else:
            chief = segments[0]['text'][:120]

    present_parts = []
    if patient_lines:
        present_parts.append('患者自述：' + '；'.join(patient_lines[:4]))
    if family_lines:
        present_parts.append('家属/第三角色补充：' + '；'.join(family_lines[:3]))
    if dissent_notes:
        present_parts.append('多角色表述差异提示：' + '；'.join(dissent_notes))
    present_illness = '\n'.join(present_parts) or '未提供现病史详情。'

    past_hits = [line for line in (patient_lines + family_lines) if re.search(r'糖尿病|高血压|手术|白内障|青光眼|近视|外伤|病史', line)]
    allergy_hits = [line for line in (patient_lines + family_lines) if re.search(r'过敏|青霉素|磺胺|滴眼液|眼药水|降糖|降压|用药|停药|漏滴', line)]
    personal_hits = [line for line in (patient_lines + family_lines) if re.search(r'吸烟|饮酒|熬夜|屏幕|电脑|手机|已婚|未婚|育有|怀孕|哺乳|退休|工作', line)]
    exam_hits = [line for line in segments if re.search(r'视力|眼压|屈光|裂隙灯|眼底|OCT|散瞳', line['text'])]
    order_hits = [line for line in doctor_lines if re.search(r'建议|复查|检查|滴眼|注意|随访|停用|避免', line)]

    return {
        'patient_name': patient.patient_name.strip(),
        'age_text': patient.age_text.strip(),
        'sex': patient.sex if patient.sex in ('男', '女', '未知') else '未知',
        'symptoms': chief,
        'present_illness': present_illness[:2500],
        'history': ('；'.join(past_hits) if past_hits else '问诊录音未明确提及既往全身及眼部手术史，待核实。')[:2000],
        'personal_marital_history': ('；'.join(personal_hits) if personal_hits else '个人用眼习惯与婚育史待补充。')[:2000],
        'allergy_medication_history': ('；'.join(allergy_hits) if allergy_hits else '药物过敏史与当前眼部/全身用药待医生当面核实。')[:2000],
        'examination': ('；'.join(f"[{h['role_label']}] {h['text']}" for h in exam_hits) if exam_hits else '待完善视力、眼压、裂隙灯及眼底检查。')[:2000],
        'auxiliary_examination': '待关联眼底彩照、黄斑/视盘 OCT 或视野报告。',
        'disease': ('、'.join(p['label'] for p in phenotypes[:2]) + '（表型方向，待医师评估）') if phenotypes else '待眼科医师结合专科检查评估',
        'treatment_medical_orders': ('；'.join(order_hits) if order_hits else ('；'.join(todos[:3]) if todos else '待明确诊断后由医师制定个体化医嘱，不自动生成处方。'))[:2000],
        'follow_up_plan': '如出现突发视力下降、剧烈眼胀痛、闪光感骤增或视野幕状遮挡，请立即眼科急诊就诊。',
        'supplement': f'来自多角色问诊录音总结（共 {len(segments)} 句，含 {len({s["role"] for s in segments})} 类角色）：\n{full_text[:1200]}',
    }


def _rule_summary(patient: ConsultationPatientContext, segments: list[dict], phenotypes: list[dict], dissent_notes: list[str]) -> dict:
    roles_present = [ROLE_LABELS[r] for r in ('doctor', 'patient', 'family', 'other') if any(s['role'] == r for s in segments)]
    discussion_lines = [
        f"1. 本次问诊共记录 {len(segments)} 段对话，参与角色包括：{'、'.join(roles_present)}。",
    ]
    if phenotypes:
        discussion_lines.append(
            '2. 识别到标准化眼科表型：' + '、'.join(f"{p['label']}（{p['hpo_id']}，原词“{p['matched_term']}”）" for p in phenotypes[:5]) + '。'
        )
    else:
        discussion_lines.append('2. 患者症状表述偏口语化，尚未匹配到典型专科表型词，需进一步引导追问眼别与起病时间。')
    family_segs = [s for s in segments if s['role'] == 'family']
    if family_segs:
        discussion_lines.append(
            f"3. 第三角色（家属/陪诊）共发言 {len(family_segs)} 次，补充信息：{family_segs[0]['text'][:90]}。"
        )
    if dissent_notes:
        discussion_lines.append('4. 检测到多角色意见分歧或用药依从性异议：' + '；'.join(dissent_notes[:3]))

    conclusion_lines = [
        '1. 现病史与主要不适已初步归集，具体眼别、起病诱因及既往慢病/过敏史仍需医生逐项当面确认（待核实）。',
    ]
    if phenotypes:
        conclusion_lines.append('2. 表型核对重点：' + phenotypes[0]['check_points'])
    if dissent_notes:
        conclusion_lines.append('3. 患者本人与陪诊家属在病程或治疗意愿上存在表述差异，写入病历前须核实准确时间线。')

    todos = [
        '核实患者双侧裸眼/矫正视力、非接触眼压及裂隙灯前节检查结果。',
    ]
    if any(p['hpo_id'] in {'HP:0012508', 'HP:0000579', 'HP:0100832', 'HP:0030593'} for p in phenotypes):
        todos.append('建议完善散瞳眼底检查及黄斑/视网膜 OCT 扫描，排查眼底器质性改变。')
    if dissent_notes:
        todos.append('针对患者与家属表述不一致的病程时长或既往用药依从性进行二次核对。')
    todos.append('将核实后的问诊摘要一键转入十段式门诊病历草稿并完成矛盾质控确认。')

    return {
        'discussion': '\n'.join(discussion_lines),
        'conclusions': '\n'.join(conclusion_lines),
        'to_do_items': todos[:5],
    }


async def _model_summary(active_settings, patient: ConsultationPatientContext, segments: list[dict], phenotypes: list[dict], dissent_notes: list[str]) -> dict:
    formatted = '\n'.join(f"[{s['role_label']}] {s['text']}" for s in segments)
    prompt = (
        '你是眼科门诊多角色问诊录音整理助手。请根据以下医患及家属对话，输出严格 JSON 对象，键为 '
        'discussion（字符串，3-5条讨论要点，用\\n分隔，必须指出第三角色补充及不同意见）、'
        'conclusions（字符串，2-3条初步资料整理结论，注明待核实之处，不直接确诊或开处方）、'
        'to_do_items（字符串数组，2-4条可执行待办事项）。不要输出 Markdown 代码块。\n'
        f'患者信息：{patient.model_dump_json()}\n'
        f'已提取表型：{json.dumps(phenotypes, ensure_ascii=False)}\n'
        f'角色异议提示：{json.dumps(dissent_notes, ensure_ascii=False)}\n'
        f'对话记录：\n{formatted[:12000]}'
    )
    raw = await answer(active_settings, [{'role': 'user', 'content': prompt}])
    cleaned = re.sub(r'^```(?:json)?\s*|\s*```$', '', raw.strip(), flags=re.IGNORECASE)
    start, end = cleaned.find('{'), cleaned.rfind('}')
    if start == -1 or end <= start:
        raise ProviderError('问诊总结模型未返回有效 JSON 对象。')
    try:
        parsed = strict_json(cleaned[start:end + 1])
    except (ValueError, TypeError) as exc:
        raise ProviderError('问诊总结模型返回的 JSON 无法解析。') from exc
    if not isinstance(parsed, dict):
        raise ProviderError('问诊总结结构无效。')
    discussion = str(parsed.get('discussion') or '').replace('\\n', '\n').strip()
    conclusions = str(parsed.get('conclusions') or '').replace('\\n', '\n').strip()
    todos_raw = parsed.get('to_do_items') or []
    if isinstance(todos_raw, str):
        todos_raw = [todos_raw]
    todos = [str(item).strip() for item in todos_raw if str(item).strip()][:6]
    if not discussion or not conclusions:
        raise ProviderError('问诊总结缺少讨论要点或初步结论。')
    return {'discussion': discussion, 'conclusions': conclusions, 'to_do_items': todos}


def install_consultations(app, db, models, user):
    router = APIRouter(prefix='/api/consultations')

    @router.get('')
    def list_consultations(account=Depends(user)):
        rows = db.all('SELECT data FROM consultations WHERE owner_id=? ORDER BY updated_at DESC, id', (account['id'],))
        items = []
        for row in rows:
            doc = json.loads(row['data'])
            items.append({
                'id': doc['id'],
                'title': doc['title'],
                'mode': doc['mode'],
                'patient': doc['patient'],
                'role_summary': doc['role_summary'],
                'segment_count': len(doc.get('segments', [])),
                'keyword_count': len(doc.get('keywords', [])),
                'has_dissent': doc['role_summary'].get('dissent_count', 0) > 0,
                'created_at': doc['created_at'],
                'updated_at': doc['updated_at'],
            })
        return items

    @router.get('/{consultation_id}')
    def get_consultation(consultation_id: str, account=Depends(user)):
        row = db.one('SELECT data FROM consultations WHERE id=? AND owner_id=?', (consultation_id, account['id']))
        if not row:
            raise HTTPException(404, '问诊总结记录不存在或无权访问。')
        return json.loads(row['data'])

    @router.delete('/{consultation_id}')
    def delete_consultation(consultation_id: str, account=Depends(user)):
        row = db.one('SELECT id FROM consultations WHERE id=? AND owner_id=?', (consultation_id, account['id']))
        if not row:
            raise HTTPException(404, '问诊总结记录不存在或无权访问。')
        db.execute('DELETE FROM consultations WHERE id=? AND owner_id=?', (consultation_id, account['id']))
        return {'message': '问诊总结记录已删除。'}

    @router.post('/summarize', status_code=201)
    async def summarize_consultation(body: ConsultationSummaryCreate, account=Depends(user)):
        segments = normalize_segments(body)
        if not segments:
            raise HTTPException(422, '未能解析出有效的问诊对话内容。')

        full_text = '\n'.join(s['text'] for s in segments)
        if body.patient.chief_complaint.strip():
            full_text = body.patient.chief_complaint.strip() + '\n' + full_text

        phenotypes = extract_phenotypes(full_text)
        keywords = extract_medical_keywords(full_text)
        dissent_notes = [f"{s['role_label']}（第{s['seq']}句）：{s['text']}" for s in segments if s['has_dissent']]

        role_counts: dict[str, int] = {}
        for s in segments:
            role_counts[s['role']] = role_counts.get(s['role'], 0) + 1
        role_summary = {
            'counts': role_counts,
            'roles_present': [
                {'role': r, 'label': ROLE_LABELS[r], 'count': role_counts[r]}
                for r in ('doctor', 'patient', 'family', 'other') if role_counts.get(r)
            ],
            'has_third_party': role_counts.get('family', 0) > 0 or role_counts.get('other', 0) > 0,
            'dissent_count': len(dissent_notes),
            'dissent_items': dissent_notes[:5],
        }

        active = models.effective(account['id'])
        if active.ai_configured:
            summary_core = await _model_summary(active, body.patient, segments, phenotypes, dissent_notes)
            mode = 'live'
        elif active.mode == 'demo':
            summary_core = _rule_summary(body.patient, segments, phenotypes, dissent_notes)
            mode = 'demo'
        else:
            raise HTTPException(503, '尚未配置 AI 服务，无法在 live 模式下生成问诊总结。')

        suggested_draft = _build_suggested_draft(
            body.patient, segments, phenotypes, dissent_notes, summary_core['to_do_items']
        )
        cid, timestamp = new_id(), now()
        title = body.title.strip() or (
            f"{body.patient.patient_name.strip() or '门诊患者'} · 问诊语音总结"
        )
        doc = {
            'id': cid,
            'title': title,
            'mode': mode,
            'patient': body.patient.model_dump(),
            'segments': segments,
            'keywords': keywords,
            'phenotypes': phenotypes,
            'role_summary': role_summary,
            'discussion': summary_core['discussion'],
            'conclusions': summary_core['conclusions'],
            'to_do_items': summary_core['to_do_items'],
            'labels': SUMMARY_LABELS,
            'suggested_draft': suggested_draft,
            'notice': '本总结用于辅助整理多角色问诊录音，不能替代医师当面核实与正式诊断。',
            'created_at': timestamp,
            'updated_at': timestamp,
        }
        db.execute(
            'INSERT INTO consultations(id,owner_id,data,created_at,updated_at) VALUES (?,?,?,?,?)',
            (cid, account['id'], json.dumps(doc, ensure_ascii=False), timestamp, timestamp),
        )
        return doc

    app.include_router(router)
