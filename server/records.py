"""Ten-section ophthalmic encounter drafts, deterministic completeness & contradiction checks.

These checks describe submitted information and internal consistency, never diagnosis accuracy or clinical risk.
Backward-compatible with legacy 6-field drafts and cases.
"""
from __future__ import annotations

import json
import re

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field

try:
    from .database import new_id, now
except ImportError:
    from database import new_id, now


class DraftInput(BaseModel):
    model_config = ConfigDict(extra='forbid')
    patient_name: str = Field(default='', max_length=50)
    age_text: str = Field(default='', max_length=20)
    sex: str = Field(default='未知', max_length=20)
    symptoms: str = Field(default='', max_length=5000)
    present_illness: str = Field(default='', max_length=5000)
    history: str = Field(default='', max_length=5000)
    personal_marital_history: str = Field(default='', max_length=5000)
    allergy_medication_history: str = Field(default='', max_length=5000)
    examination: str = Field(default='', max_length=5000)
    auxiliary_examination: str = Field(default='', max_length=5000)
    image_ids: list[str] = Field(default_factory=list, max_length=8)
    supplement: str = Field(default='', max_length=5000)
    disease: str = Field(default='', max_length=200)
    treatment_medical_orders: str = Field(default='', max_length=5000)
    follow_up_plan: str = Field(default='', max_length=5000)
    confirmed_conflicts: list[str] = Field(default_factory=list, max_length=20)
    step: int = Field(default=0, ge=0, le=3, strict=True)
    case_id: str | None = Field(default=None, max_length=64)


class DraftUpdate(DraftInput):
    version: int = Field(ge=1, strict=True)


def parsed_age(value):
    text = str(value).strip()
    if not re.fullmatch(r'[0-9]{1,3}', text):
        return None
    value = int(text)
    return value if 0 <= value <= 120 else None


def case_matches(data, case):
    return (
        parsed_age(data.get('age_text', '')) == case.get('age')
        and parsed_age(data.get('age_text', '')) is not None
        and all(
            str(data.get(key, '')).strip() == str(case.get(key, '')).strip()
            for key in ['patient_name', 'sex', 'symptoms', 'history', 'examination']
        )
        and data.get('image_ids', []) == case.get('image_ids', [])
    )


def public_image(row):
    return {key: row[key] for key in ['id', 'name', 'modality', 'width', 'height']}


def _eye_side(text: str) -> str | None:
    if not text:
        return None
    if re.search(r'双眼|双侧|ou\b', text, re.IGNORECASE):
        return 'both'
    has_left = bool(re.search(r'左眼|左侧|os\b', text, re.IGNORECASE))
    has_right = bool(re.search(r'右眼|右侧|od\b', text, re.IGNORECASE))
    if has_left and has_right:
        return 'both'
    if has_left:
        return 'left'
    if has_right:
        return 'right'
    return None


ALLERGY_DRUG_RULES: list[tuple[str, str, re.Pattern, re.Pattern, str]] = [
    (
        'conflict_allergy_sulfa',
        '磺胺类过敏与碳酸酐酶抑制剂/磺胺医嘱冲突',
        re.compile(r'磺胺[^\n。；]{0,10}过敏|过敏[^\n。；]{0,12}磺胺'),
        re.compile(r'乙酰唑胺|布林佐胺|多佐胺|磺胺'),
        '过敏史记录存在磺胺类过敏，但治疗医嘱中出现碳酸酐酶抑制剂（乙酰唑胺/布林佐胺/多佐胺）或磺胺类药物，请核实禁忌！',
    ),
    (
        'conflict_allergy_penicillin',
        '青霉素/β-内酰胺过敏与同类抗菌医嘱冲突',
        re.compile(r'(?:青霉素|阿莫西林|头孢)[^\n。；]{0,10}过敏|过敏[^\n。；]{0,12}(?:青霉素|阿莫西林|头孢)'),
        re.compile(r'青霉素|阿莫西林|氨苄西林|哌拉西林'),
        '过敏史提示青霉素/β-内酰胺类过敏，但医嘱或用药方案中出现同类抗菌药物，请立即人工复核！',
    ),
    (
        'conflict_allergy_quinolone',
        '喹诺酮类过敏与左氧氟沙星/莫西沙星滴眼液冲突',
        re.compile(r'(?:左氧氟沙星|莫西沙星|氧氟沙星|喹诺酮|沙星)[^\n。；]{0,10}过敏|过敏[^\n。；]{0,12}(?:左氧氟沙星|莫西沙星|喹诺酮|沙星)'),
        re.compile(r'左氧氟沙星|莫西沙星|氧氟沙星|妥布霉素地塞米松|加替沙星'),
        '过敏史记录氟喹诺酮类过敏，但医嘱方案中包含沙星类抗菌滴眼液，请人工核实替换！',
    ),
    (
        'conflict_allergy_atropine',
        '阿托品/散瞳剂过敏与散瞳医嘱冲突',
        re.compile(r'(?:阿托品|托吡卡胺|散瞳)[^\n。；]{0,10}过敏|过敏[^\n。；]{0,12}(?:阿托品|托吡卡胺)'),
        re.compile(r'阿托品|托吡卡胺|散瞳'),
        '过敏史提示阿托品或托吡卡胺过敏，但检查/医嘱中含散瞳或阿托品方案，请核对安全性！',
    ),
]


def detect_clinical_conflicts(record: dict, sections: dict | None = None) -> list[dict]:
    """Detect deterministic internal clinical contradictions across 10-section EMR."""
    sec = sections or {}
    chief = f"{record.get('symptoms', '')} {sec.get('chief_complaint', '')}".strip()
    present = f"{record.get('present_illness', '')} {record.get('supplement', '')} {sec.get('present_illness', '')}".strip()
    past = f"{record.get('history', '')} {sec.get('past_history', sec.get('history', ''))}".strip()
    personal = f"{record.get('personal_marital_history', '')} {sec.get('personal_marital_history', '')}".strip()
    allergy = f"{record.get('allergy_medication_history', '')} {past} {sec.get('allergy_medication_history', '')}".strip()
    exam = f"{record.get('examination', '')} {sec.get('ophthalmic_examination', sec.get('examination', ''))}".strip()
    aux = f"{record.get('auxiliary_examination', '')} {sec.get('auxiliary_examination', '')}".strip()
    diag = f"{record.get('disease', '')} {sec.get('preliminary_diagnosis', sec.get('assessment', ''))}".strip()
    orders = f"{record.get('treatment_medical_orders', '')} {sec.get('treatment_medical_orders', '')}".strip()

    conflicts: list[dict] = []

    # 1. Laterality contradiction (left eye chief complaint vs right eye only exam/diagnosis)
    chief_side = _eye_side(chief)
    exam_side = _eye_side(exam)
    diag_side = _eye_side(diag)
    if chief_side in ('left', 'right') and exam_side in ('left', 'right') and chief_side != exam_side:
        c_label = '左眼' if chief_side == 'left' else '右眼'
        e_label = '左眼' if exam_side == 'left' else '右眼'
        conflicts.append({
            'id': 'conflict_laterality_exam',
            'section': 'ophthalmic_examination',
            'section_label': '眼科专科检查',
            'severity': 'high',
            'title': f'主诉眼别（{c_label}）与专科检查眼别（仅{e_label}）不一致',
            'detail': f'主诉记录为{c_label}不适，但眼科专科检查仅描述了{e_label}体征，请核实是否存在左右眼笔误或漏记对侧眼检查。',
        })
    elif chief_side in ('left', 'right') and diag_side in ('left', 'right') and chief_side != diag_side:
        c_label = '左眼' if chief_side == 'left' else '右眼'
        d_label = '左眼' if diag_side == 'left' else '右眼'
        conflicts.append({
            'id': 'conflict_laterality_diagnosis',
            'section': 'preliminary_diagnosis',
            'section_label': '初步诊断',
            'severity': 'high',
            'title': f'主诉眼别（{c_label}）与初步诊断眼别（{d_label}）不一致',
            'detail': f'主诉记录为{c_label}，但初步诊断/评估方向写为{d_label}，请医生核对眼别一致性。',
        })

    # 2. Allergy vs Medication / Medical Orders conflicts
    for cid, title, allergy_pat, order_pat, detail in ALLERGY_DRUG_RULES:
        if allergy_pat.search(allergy) and order_pat.search(orders):
            conflicts.append({
                'id': cid,
                'section': 'treatment_medical_orders',
                'section_label': '治疗方案与医嘱建议',
                'severity': 'high',
                'title': title,
                'detail': detail,
            })

    # 3. Glaucoma / Elevated IOP vs mydriatic / atropine order warning
    if (re.search(r'闭角型青光眼|眼压升高|高眼压', f'{chief} {past} {exam} {diag}')
            and re.search(r'阿托品|散瞳', orders)
            and not re.search(r'慎用|禁忌|避免散瞳|排查前房角后', orders)):
        conflicts.append({
            'id': 'conflict_iop_mydriasis',
            'section': 'treatment_medical_orders',
            'section_label': '治疗方案与医嘱建议',
            'severity': 'high',
            'title': '高眼压/闭角风险与散瞳或阿托品医嘱存在潜在冲突',
            'detail': '记录中提示眼压升高或闭角型青光眼相关表述，医嘱含散瞳/阿托品字样，请核实前房深度与房角状态。',
        })

    # 4. Age vs Marital / Fertility history contradiction
    age = parsed_age(record.get('age_text', record.get('age', '')))
    if age is not None and age < 18 and re.search(r'已婚|育有\d*子|育有\d*女|配偶', personal):
        conflicts.append({
            'id': 'conflict_age_marital',
            'section': 'personal_marital_history',
            'section_label': '个人史与婚育史',
            'severity': 'medium',
            'title': f'患者年龄（{age}岁）与婚育史描述存在逻辑矛盾',
            'detail': f'患者登记年龄为 {age} 岁（未成年），但个人史与婚育史中记录了已婚/育有子女，请核实年龄或婚育史录入是否有误。',
        })

    # 5. Sex vs Pregnancy/Lactation contradiction
    sex = str(record.get('sex', '')).strip()
    if sex == '男' and re.search(r'妊娠|怀孕|孕\d+周|哺乳期|顺产|剖宫产', f'{personal} {past}'):
        conflicts.append({
            'id': 'conflict_sex_pregnancy',
            'section': 'personal_marital_history',
            'section_label': '个人史与婚育史',
            'severity': 'medium',
            'title': '患者性别（男）与妊娠/哺乳/分娩记录冲突',
            'detail': '患者性别登记为男，但个人史/婚育史中出现妊娠、哺乳或分娩描述，请核实患者性别或病史文本。',
        })

    # 6. Past history negation vs diabetes/hypertension retinopathy findings
    if (re.search(r'否认糖尿病|无糖尿病', past)
            and re.search(r'糖尿病视网膜病变|糖网|胰岛素|二甲双胍', f'{present} {allergy} {aux} {diag}')):
        conflicts.append({
            'id': 'conflict_diabetes_history',
            'section': 'past_history',
            'section_label': '既往史',
            'severity': 'medium',
            'title': '既往史“无/否认糖尿病”与降糖用药或糖网记录前后矛盾',
            'detail': '既往史写明无或否认糖尿病，但用药/检查/诊断中提及降糖药物或糖尿病视网膜病变，请重新核实全身慢病史。',
        })

    return conflicts


def review_record(data, analysis=None, text_mode=None):
    """A reproducible completeness & contradiction checklist without generated clinical facts."""
    items = []

    def check(field, label, status, message):
        items.append({'field': field, 'label': label, 'status': status, 'message': message})

    check(
        'patient_name',
        '患者姓名',
        'recorded' if data.get('patient_name', '').strip() else 'missing',
        '已填写姓名。' if data.get('patient_name', '').strip() else '请填写本次患者姓名。',
    )
    valid_age = parsed_age(data.get('age_text', '')) is not None
    check(
        'age_text',
        '年龄',
        'recorded' if valid_age else 'missing',
        '已填写 0–120 岁整数。' if valid_age else '年龄未填写或不是 0–120 岁整数。',
    )
    sex = data.get('sex', '').strip()
    check(
        'sex',
        '性别',
        'recorded' if sex and sex != '未知' else 'pending',
        '已记录填写值。' if sex and sex != '未知' else '性别未知或待补充。',
    )
    for field, label in [
        ('symptoms', '主诉'),
        ('history', '既往病史与用药'),
        ('examination', '相关检查信息'),
        ('supplement', '补充问诊'),
    ]:
        content = data.get(field, '').strip()
        present = bool(content) and (field != 'symptoms' or len(content) >= 2)
        check(
            field,
            label,
            'recorded' if present else 'missing',
            '已记录填写内容，尚未核实真实性。' if present else f'{label}尚未完整填写；未填写不表示无相关情况。',
        )
    images = data.get('image_ids', [])
    check(
        'image_ids',
        '检查图像',
        'recorded' if images else 'pending',
        f'已关联 {len(images)} 张归当前账户所有的图像。' if images else '尚未关联检查图像。',
    )
    has_analysis = bool(analysis)
    analysis_mode = analysis.get('mode', 'unknown') if has_analysis else 'none'
    check(
        'analysis',
        '图像分析来源',
        'recorded' if has_analysis and analysis_mode == 'live' else 'pending',
        '已保存外部服务分析，结论仍待专业复核。'
        if analysis_mode == 'live'
        else '当前为演示分析，样例分类不是患者医学证据。'
        if analysis_mode == 'demo'
        else '尚无可关联的图像分析结果。',
    )

    specialist_sections = [
        ('personal_marital_history', '个人史与婚育史'),
        ('allergy_medication_history', '过敏与用药史'),
        ('auxiliary_examination', '辅助检查与影像摘要'),
        ('treatment_medical_orders', '治疗方案与医嘱建议'),
        ('follow_up_plan', '随访计划'),
    ]
    specialist_status = [
        {
            'field': key,
            'label': label,
            'status': 'recorded' if str(data.get(key, '')).strip() else 'pending',
        }
        for key, label in specialist_sections
    ]

    conflicts = detect_clinical_conflicts(data)
    confirmed_ids = set(data.get('confirmed_conflicts') or [])
    for c in conflicts:
        c['confirmed'] = c['id'] in confirmed_ids

    evidence = [
        {
            'label': '患者资料与补充问诊',
            'source': 'user_input',
            'detail': '用户录入内容；本检查不验证医学真实性。',
            'mode': 'recorded',
        },
        {
            'label': '检查图像',
            'source': 'uploaded_files',
            'detail': f'已关联 {len(images)} 张图像；文件格式校验不等于医学质量评估。',
            'mode': 'recorded' if images else 'missing',
        },
        {
            'label': '图像分析',
            'source': 'image_service' if analysis_mode == 'live' else 'local_demo' if analysis_mode == 'demo' else 'none',
            'detail': '外部服务返回结果，需专业复核。'
            if analysis_mode == 'live'
            else '固定演示样例，不是实际医学推断。'
            if analysis_mode == 'demo'
            else '未获得图像分析。',
            'mode': analysis_mode,
        },
    ]
    if text_mode:
        evidence.append({
            'label': '报告文字摘要',
            'source': 'text_model' if text_mode == 'live' else 'local_template',
            'detail': '配置的文本模型整理，未验证医学正确性。'
            if text_mode == 'live'
            else '本地演示模板整理，未调用文本模型。',
            'mode': text_mode,
        })
    return {
        'complete_count': sum(item['status'] == 'recorded' for item in items),
        'total_count': len(items),
        'items': items,
        'specialist_sections': specialist_status,
        'conflicts': conflicts,
        'unconfirmed_conflict_count': sum(not c['confirmed'] for c in conflicts),
        'evidence': evidence,
        'notice': '本检查仅表示资料完整性、前后一致性提示与来源，不是诊断准确率或疾病风险评估。',
    }


def review_markdown(review):
    missing = [f'- {item["label"]}：{item["message"]}' for item in review['items'] if item['status'] != 'recorded']
    conflicts = review.get('conflicts') or []
    conflict_lines = [
        f'- [{ "已人工确认" if c.get("confirmed") else "待确认" }] {c["title"]}：{c["detail"]}'
        for c in conflicts
    ]
    sources = [f'- {item["label"]}：{item["detail"]}' for item in review['evidence']]
    text = (
        '## 资料完整性检查\n\n'
        + review['notice']
        + '\n\n'
        + ('\n'.join(missing) if missing else '当前检查项均有记录；记录完整不代表医学结论正确。')
    )
    if conflict_lines:
        text += '\n\n## 前后一致性核对记录\n\n' + '\n'.join(conflict_lines)
    text += '\n\n## 资料来源\n\n' + '\n'.join(sources) + '\n\n'
    return text


class DraftStore:
    def __init__(self, db, owned, image_records):
        self.db, self.owned, self.image_records = db, owned, image_records

    def normalize(self, data, owner_id):
        defaults = DraftInput().model_dump()
        merged = {**defaults, **{k: v for k, v in data.items() if k in defaults}}
        images = self.image_records(merged['image_ids'], owner_id)
        linked = None
        if merged['case_id']:
            linked = json.loads(self.owned('cases', merged['case_id'], owner_id)['data'])
            if not case_matches(merged, linked):
                linked = None
        result = dict(merged)
        if linked is None:
            result['case_id'] = None
        result['step'] = min(result['step'], 3 if linked and linked.get('analysis') else 1)
        result['confirmed_conflicts'] = list(dict.fromkeys(str(x) for x in result.get('confirmed_conflicts', []) if str(x).strip()))[:20]
        return result, images, linked

    def present(self, row, owner_id):
        data, images, linked = self.normalize(json.loads(row['data']), owner_id)
        return {
            **data,
            'id': row['id'],
            'version': row['version'],
            'created_at': row['created_at'],
            'updated_at': row['updated_at'],
            'images': [public_image(image) for image in images],
            'linked_case': linked,
        }

    def get(self, draft_id, owner_id):
        return self.present(self.owned('drafts', draft_id, owner_id), owner_id)

    def list(self, owner_id):
        return [
            self.present(row, owner_id)
            for row in self.db.all('SELECT * FROM drafts WHERE owner_id=? ORDER BY updated_at DESC,id', (owner_id,))
        ]

    def create(self, body, owner_id):
        data, _, _ = self.normalize(body.model_dump(), owner_id)
        draft_id, timestamp = new_id(), now()
        self.db.execute(
            'INSERT INTO drafts(id,owner_id,data,version,created_at,updated_at) VALUES (?,?,?,?,?,?)',
            (draft_id, owner_id, json.dumps(data, ensure_ascii=False), 1, timestamp, timestamp),
        )
        return self.get(draft_id, owner_id)

    def update(self, draft_id, body, owner_id):
        self.owned('drafts', draft_id, owner_id)
        data, _, _ = self.normalize(body.model_dump(exclude={'version'}), owner_id)
        changed = self.db.execute(
            'UPDATE drafts SET data=?,version=version+1,updated_at=? WHERE id=? AND owner_id=? AND version=?',
            (json.dumps(data, ensure_ascii=False), now(), draft_id, owner_id, body.version),
        )
        if not changed:
            raise HTTPException(409, '草稿已被另一页面修改。当前内容未覆盖，请重新读取草稿后再保存。')
        return self.get(draft_id, owner_id)
