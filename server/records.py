"""Incomplete encounter drafts and deterministic documentation checks.

These checks describe submitted information, never diagnosis quality or medical risk.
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
    history: str = Field(default='', max_length=5000)
    examination: str = Field(default='', max_length=5000)
    image_ids: list[str] = Field(default_factory=list, max_length=8)
    supplement: str = Field(default='', max_length=5000)
    disease: str = Field(default='', max_length=200)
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
    return (parsed_age(data['age_text']) == case.get('age')
            and parsed_age(data['age_text']) is not None
            and all(data[key].strip() == str(case.get(key, '')).strip()
                    for key in ['patient_name', 'sex', 'symptoms', 'history', 'examination'])
            and data['image_ids'] == case.get('image_ids', []))


def public_image(row):
    return {key: row[key] for key in ['id', 'name', 'modality', 'width', 'height']}


def review_record(data, analysis=None, text_mode=None):
    """A reproducible completeness checklist without generated clinical facts."""
    items = []

    def check(field, label, status, message):
        items.append({'field': field, 'label': label, 'status': status, 'message': message})

    check('patient_name', '患者姓名', 'recorded' if data.get('patient_name', '').strip() else 'missing',
          '已填写姓名。' if data.get('patient_name', '').strip() else '请填写本次患者姓名。')
    valid_age = parsed_age(data.get('age_text', '')) is not None
    check('age_text', '年龄', 'recorded' if valid_age else 'missing',
          '已填写 0–120 岁整数。' if valid_age else '年龄未填写或不是 0–120 岁整数。')
    sex = data.get('sex', '').strip()
    check('sex', '性别', 'recorded' if sex and sex != '未知' else 'pending',
          '已记录填写值。' if sex and sex != '未知' else '性别未知或待补充。')
    for field, label in [('symptoms', '主诉'), ('history', '既往病史与用药'),
                         ('examination', '相关检查信息'), ('supplement', '补充问诊')]:
        content = data.get(field, '').strip()
        present = bool(content) and (field != 'symptoms' or len(content) >= 2)
        check(field, label, 'recorded' if present else 'missing',
              '已记录填写内容，尚未核实真实性。' if present else f'{label}尚未完整填写；未填写不表示无相关情况。')
    images = data.get('image_ids', [])
    check('image_ids', '检查图像', 'recorded' if images else 'pending',
          f'已关联 {len(images)} 张归当前账户所有的图像。' if images else '尚未关联检查图像。')
    has_analysis = bool(analysis)
    analysis_mode = analysis.get('mode', 'unknown') if has_analysis else 'none'
    check('analysis', '图像分析来源', 'recorded' if has_analysis and analysis_mode == 'live' else 'pending',
          '已保存外部服务分析，结论仍待专业复核。' if analysis_mode == 'live' else
          '当前为演示分析，样例分类不是患者医学证据。' if analysis_mode == 'demo' else '尚无可关联的图像分析结果。')
    evidence = [
        {'label': '患者资料与补充问诊', 'source': 'user_input', 'detail': '用户录入内容；本检查不验证医学真实性。', 'mode': 'recorded'},
        {'label': '检查图像', 'source': 'uploaded_files', 'detail': f'已关联 {len(images)} 张图像；文件格式校验不等于医学质量评估。', 'mode': 'recorded' if images else 'missing'},
        {'label': '图像分析', 'source': 'image_service' if analysis_mode == 'live' else 'local_demo' if analysis_mode == 'demo' else 'none',
         'detail': '外部服务返回结果，需专业复核。' if analysis_mode == 'live' else '固定演示样例，不是实际医学推断。' if analysis_mode == 'demo' else '未获得图像分析。', 'mode': analysis_mode},
    ]
    if text_mode:
        evidence.append({'label': '报告文字摘要', 'source': 'text_model' if text_mode == 'live' else 'local_template',
                         'detail': '配置的文本模型整理，未验证医学正确性。' if text_mode == 'live' else '本地演示模板整理，未调用文本模型。', 'mode': text_mode})
    return {'complete_count': sum(item['status'] == 'recorded' for item in items),
            'total_count': len(items), 'items': items, 'evidence': evidence,
            'notice': '本检查仅表示资料完整性与来源，不是诊断准确率或疾病风险评估。'}


def review_markdown(review):
    missing = [f'- {item["label"]}：{item["message"]}' for item in review['items'] if item['status'] != 'recorded']
    sources = [f'- {item["label"]}：{item["detail"]}' for item in review['evidence']]
    return ('## 资料完整性检查\n\n' + review['notice'] + '\n\n'
            + ('\n'.join(missing) if missing else '当前检查项均有记录；记录完整不代表医学结论正确。')
            + '\n\n## 资料来源\n\n' + '\n'.join(sources) + '\n\n')


class DraftStore:
    def __init__(self, db, owned, image_records):
        self.db, self.owned, self.image_records = db, owned, image_records

    def normalize(self, data, owner_id):
        # Validate referenced objects before comparing contents; foreign IDs are 404.
        images = self.image_records(data['image_ids'], owner_id)
        linked = None
        if data['case_id']:
            linked = json.loads(self.owned('cases', data['case_id'], owner_id)['data'])
            if not case_matches(data, linked):
                linked = None
        result = dict(data)
        if linked is None:
            result['case_id'] = None
        result['step'] = min(result['step'], 3 if linked and linked.get('analysis') else 1)
        return result, images, linked

    def present(self, row, owner_id):
        data, images, linked = self.normalize(json.loads(row['data']), owner_id)
        return {**data, 'id': row['id'], 'version': row['version'], 'created_at': row['created_at'],
                'updated_at': row['updated_at'], 'images': [public_image(image) for image in images], 'linked_case': linked}

    def get(self, draft_id, owner_id):
        return self.present(self.owned('drafts', draft_id, owner_id), owner_id)

    def list(self, owner_id):
        return [self.present(row, owner_id) for row in self.db.all(
            'SELECT * FROM drafts WHERE owner_id=? ORDER BY updated_at DESC,id', (owner_id,))]

    def create(self, body, owner_id):
        data, _, _ = self.normalize(body.model_dump(), owner_id)
        draft_id, timestamp = new_id(), now()
        self.db.execute('INSERT INTO drafts(id,owner_id,data,version,created_at,updated_at) VALUES (?,?,?,?,?,?)',
                        (draft_id, owner_id, json.dumps(data, ensure_ascii=False), 1, timestamp, timestamp))
        return self.get(draft_id, owner_id)

    def update(self, draft_id, body, owner_id):
        self.owned('drafts', draft_id, owner_id)
        data, _, _ = self.normalize(body.model_dump(exclude={'version'}), owner_id)
        changed = self.db.execute('UPDATE drafts SET data=?,version=version+1,updated_at=? '
                                  'WHERE id=? AND owner_id=? AND version=?',
                                  (json.dumps(data, ensure_ascii=False), now(), draft_id, owner_id, body.version))
        if not changed:
            raise HTTPException(409, '草稿已被另一页面修改。当前内容未覆盖，请重新读取草稿后再保存。')
        return self.get(draft_id, owner_id)
