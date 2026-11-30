"""Build the public 200-record synthetic ophthalmic QC dataset."""
from __future__ import annotations

import json
from pathlib import Path

DATASET_PATH = Path(__file__).with_name('emr_qc_200.jsonl')


def _base(index: int) -> dict:
    return {
        'patient_name': f'合成样例患者-{index:04d}',
        'age_text': '42',
        'sex': '女',
        'symptoms': '双眼干涩一周',
        'present_illness': '干涩间歇出现，当前无其他补充描述。',
        'history': '未提供既往病史',
        'personal_marital_history': '未提供个人史',
        'allergy_medication_history': '未提供过敏和用药信息',
        'examination': '双眼视力 0.8；双眼眼压 16 mmHg；裂隙灯检查已记录；眼底检查已记录。',
        'auxiliary_examination': '未提供辅助检查',
        'disease': '待专业人员评估',
        'treatment_medical_orders': '未提供治疗医嘱',
        'follow_up_plan': '按后续专业评估安排随访。',
    }


def _adversary(rule_id: str, index: int) -> tuple[dict, list[str]]:
    record = _base(index)
    expected = [rule_id]
    if rule_id == 'conflict_laterality_exam':
        record.update(symptoms='左眼不适三天', examination='右眼视力 0.8，右眼裂隙灯检查已记录。')
    elif rule_id == 'conflict_laterality_diagnosis':
        record.update(symptoms='左眼不适三天', disease='右眼角膜炎评估方向')
    elif rule_id == 'conflict_laterality_orders':
        record.update(symptoms='左眼不适三天', treatment_medical_orders='右眼人工泪液使用记录')
    elif rule_id == 'conflict_allergy_sulfa':
        record.update(allergy_medication_history='磺胺类药物过敏', treatment_medical_orders='乙酰唑胺用药记录待核对')
    elif rule_id == 'conflict_allergy_penicillin':
        record.update(allergy_medication_history='青霉素过敏', treatment_medical_orders='头孢类药物用药记录待核对')
    elif rule_id == 'conflict_allergy_quinolone':
        record.update(allergy_medication_history='喹诺酮类过敏', treatment_medical_orders='莫西沙星用药记录待核对')
    elif rule_id == 'conflict_allergy_atropine':
        record.update(allergy_medication_history='阿托品过敏', treatment_medical_orders='托吡卡胺检查记录待核对')
    elif rule_id == 'conflict_iop_mydriasis':
        record.update(examination='眼压 30 mmHg', disease='高眼压待评估', treatment_medical_orders='阿托品散瞳检查')
    elif rule_id == 'conflict_corneal_ulcer_steroid':
        record.update(disease='角膜溃疡待专业评估', treatment_medical_orders='地塞米松滴眼液记录待核对', follow_up_plan='已安排复查。')
    elif rule_id == 'conflict_asthma_timolol':
        record.update(history='哮喘病史', treatment_medical_orders='噻吗洛尔用药记录待核对')
    elif rule_id == 'conflict_age_marital':
        record.update(age_text='14', personal_marital_history='已婚')
    elif rule_id == 'conflict_sex_pregnancy':
        record.update(sex='男', personal_marital_history='妊娠记录待核对')
    elif rule_id == 'conflict_diabetes_history':
        record.update(history='否认糖尿病', disease='糖尿病视网膜病变待核对')
    elif rule_id == 'conflict_iop_numeric_normal':
        record.update(examination='右眼眼压 22 mmHg，眼压正常。')
    elif rule_id == 'conflict_iop_out_of_range':
        record.update(examination='右眼眼压 99 mmHg。')
    elif rule_id == 'conflict_visual_acuity_normal':
        record.update(examination='右眼视力 0.1，视力正常。')
    elif rule_id == 'conflict_duration':
        record.update(symptoms='主诉病程三天，左眼干涩。', present_illness='症状持续两周。')
    elif rule_id == 'conflict_exam_measurement':
        record.update(examination='未检查；视力：0.5。')
    elif rule_id == 'redflag_sudden_vision_loss':
        record.update(symptoms='突发左眼视力下降')
    elif rule_id == 'redflag_retinal_detachment':
        record.update(symptoms='右眼飞蚊骤增并有闪光和幕状遮挡', examination='已记录散瞳眼底周边检查。')
    elif rule_id == 'redflag_acute_angle_glaucoma':
        record.update(symptoms='眼痛伴虹视与恶心')
    elif rule_id == 'redflag_chemical_injury':
        record.update(present_illness='化学液体溅入眼内后出现不适。')
    elif rule_id == 'redflag_open_globe':
        record.update(present_illness='锐器伤入眼后视力变化。')
        expected.append('redflag_trauma_followup')
    elif rule_id == 'redflag_corneal_ulcer':
        record.update(disease='角膜溃疡待评估', follow_up_plan='')
    elif rule_id == 'redflag_contact_lens_red_eye':
        record.update(history='正在使用隐形眼镜', symptoms='隐形眼镜使用后眼红。', examination='未记录角膜检查。')
    elif rule_id == 'missing_glaucoma_measurements':
        record.update(disease='青光眼评估方向', examination='外观检查已记录。', auxiliary_examination='未提供影像。')
    elif rule_id == 'missing_cataract_visual_acuity':
        record.update(disease='白内障评估方向', examination='裂隙灯见晶状体混浊。')
    elif rule_id == 'missing_macular_oct':
        record.update(symptoms='左眼视物变形', examination='视力检查已记录。')
    elif rule_id == 'missing_diabetic_retina_exam':
        record.update(disease='糖尿病视网膜病变评估方向', examination='视力和眼压已记录。')
    elif rule_id == 'missing_uveitis_slit_lamp':
        record.update(disease='葡萄膜炎评估方向', examination='一般检查已记录。')
    elif rule_id == 'missing_floaters_fundus_exam':
        record.update(symptoms='近期出现飞蚊症', examination='视力检查已记录。')
    elif rule_id == 'redflag_trauma_followup':
        record.update(symptoms='眼外伤后有眼部不适。', follow_up_plan='')
    else:
        raise ValueError(f'No synthetic case builder for rule: {rule_id}')
    return record, expected


def build_records(rule_ids: list[str]) -> list[dict]:
    if len(rule_ids) != 32 or len(set(rule_ids)) != len(rule_ids):
        raise ValueError('Expected 32 unique rule identifiers.')
    records = []
    for index in range(1, 101):
        records.append({
            'id': f'control-{index:03d}',
            'cohort': 'compliant',
            'expected_conflicts': [],
            'record': _base(index),
        })
    for index in range(1, 101):
        rule_id = rule_ids[(index - 1) % len(rule_ids)]
        record, expected = _adversary(rule_id, index)
        records.append({
            'id': f'adversarial-{index:03d}',
            'cohort': 'adversarial',
            'expected_conflicts': expected,
            'record': record,
        })
    return records


def write_dataset(rule_ids: list[str]) -> Path:
    records = build_records(rule_ids)
    DATASET_PATH.write_text(
        ''.join(json.dumps(record, ensure_ascii=False, sort_keys=True) + '\n' for record in records),
        encoding='utf-8',
    )
    return DATASET_PATH


if __name__ == '__main__':
    from server.emr_qc import QC_RULE_CATALOG

    path = write_dataset([row[0] for row in QC_RULE_CATALOG])
    print(f'Wrote {path} ({200} synthetic cases)')
