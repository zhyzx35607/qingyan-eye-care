"""Deterministic ten-section ophthalmology record consistency checks.

This module checks documentation consistency and missing documentation signals.
It does not establish diagnoses, estimate disease risk, or prescribe treatment.
Every finding points back to submitted fields and requires human review.
"""
from __future__ import annotations

import re

SECTION_BY_FIELD = {
    'symptoms': 'chief_complaint',
    'present_illness': 'present_illness',
    'history': 'past_history',
    'personal_marital_history': 'personal_marital_history',
    'allergy_medication_history': 'allergy_medication_history',
    'examination': 'ophthalmic_examination',
    'auxiliary_examination': 'auxiliary_examination',
    'disease': 'preliminary_diagnosis',
    'treatment_medical_orders': 'treatment_medical_orders',
    'follow_up_plan': 'follow_up_plan',
}
FIELD_LABELS = {
    'symptoms': '主诉',
    'present_illness': '现病史',
    'history': '既往史',
    'personal_marital_history': '个人史与婚育史',
    'allergy_medication_history': '过敏与用药史',
    'examination': '眼科专科检查',
    'auxiliary_examination': '辅助检查与影像',
    'disease': '初步诊断与评估方向',
    'treatment_medical_orders': '治疗方案与医嘱',
    'follow_up_plan': '随访计划',
}

QC_RULE_CATALOG = [
    ('conflict_laterality_exam', '主诉与专科检查左右眼不一致', 'Blocker'),
    ('conflict_laterality_diagnosis', '主诉与初步诊断左右眼不一致', 'Blocker'),
    ('conflict_laterality_orders', '主诉与治疗医嘱左右眼不一致', 'Blocker'),
    ('conflict_allergy_sulfa', '磺胺类过敏与医嘱交叉核对', 'Blocker'),
    ('conflict_allergy_penicillin', 'β-内酰胺类过敏与医嘱交叉核对', 'Blocker'),
    ('conflict_allergy_quinolone', '喹诺酮类过敏与医嘱交叉核对', 'Blocker'),
    ('conflict_allergy_atropine', '散瞳剂过敏与医嘱交叉核对', 'Blocker'),
    ('conflict_iop_mydriasis', '高眼压/闭角记录与散瞳医嘱核对', 'Blocker'),
    ('conflict_corneal_ulcer_steroid', '角膜溃疡与激素类用药核对', 'Blocker'),
    ('conflict_asthma_timolol', '哮喘史与噻吗洛尔医嘱核对', 'Blocker'),
    ('conflict_age_marital', '年龄与婚育史记录核对', 'Warning'),
    ('conflict_sex_pregnancy', '性别登记与妊娠/分娩记录核对', 'Warning'),
    ('conflict_diabetes_history', '糖尿病病史与相关用药/检查核对', 'Warning'),
    ('conflict_iop_numeric_normal', '眼压数值与“正常”文字记录核对', 'Blocker'),
    ('conflict_iop_out_of_range', '眼压记录值的单位与录入核对', 'Warning'),
    ('conflict_visual_acuity_normal', '视力数值与“正常”文字记录核对', 'Warning'),
    ('conflict_duration', '主诉与现病史病程时长核对', 'Warning'),
    ('conflict_exam_measurement', '检查结论与已录入测量值核对', 'Warning'),
    ('redflag_sudden_vision_loss', '突发视力下降但未记录紧急评估安排', 'Blocker'),
    ('redflag_retinal_detachment', '飞蚊/闪光/幕状遮挡未记录眼底急查', 'Blocker'),
    ('redflag_acute_angle_glaucoma', '急性闭角表现未记录紧急评估安排', 'Blocker'),
    ('redflag_chemical_injury', '化学暴露未记录紧急眼科评估', 'Blocker'),
    ('redflag_open_globe', '开放伤疑点未记录紧急转诊', 'Blocker'),
    ('redflag_corneal_ulcer', '角膜溃疡未记录专科评估/复查安排', 'Blocker'),
    ('redflag_contact_lens_red_eye', '隐形眼镜相关红眼缺少角膜检查记录', 'Warning'),
    ('missing_glaucoma_measurements', '青光眼评估缺少眼压/视野/视盘记录', 'Info'),
    ('missing_cataract_visual_acuity', '白内障评估缺少视力记录', 'Info'),
    ('missing_macular_oct', '黄斑问题缺少 OCT/眼底影像记录', 'Info'),
    ('missing_diabetic_retina_exam', '糖尿病视网膜问题缺少眼底检查记录', 'Info'),
    ('missing_uveitis_slit_lamp', '葡萄膜炎记录缺少裂隙灯所见', 'Info'),
    ('missing_floaters_fundus_exam', '新发飞蚊/闪光缺少眼底周边检查记录', 'Warning'),
    ('redflag_trauma_followup', '眼外伤未记录专科复核或转诊安排', 'Blocker'),
]

_NEGATION = re.compile(r'(?:否认|无|未见|未诉|没有|不伴|未出现|排除)[^，。；,;\n]{0,12}$')
_URGENT_PLAN = re.compile(r'急诊|急查|立即|紧急|尽快就医|及时就医|加急|当天|当日|转诊|转眼科')
_EYE_SIDE = {
    'left': re.compile(r'左眼|左侧|(?<![A-Za-z])OS(?![A-Za-z])', re.IGNORECASE),
    'right': re.compile(r'右眼|右侧|(?<![A-Za-z])OD(?![A-Za-z])', re.IGNORECASE),
}
_ALIAS_SIDE = re.compile(r'(?<![A-Za-z])(?:左|右)(?=眼压|视力|眼)', re.IGNORECASE)
_CHINESE_NUMBERS = {'一': 1, '两': 2, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9, '十': 10, '半': 0.5}


def _text(record: dict, sections: dict, field: str, section_key: str | None = None) -> str:
    first = str(record.get(field, '') or '').strip()
    second = str(sections.get(section_key or SECTION_BY_FIELD[field], '') or '').strip()
    return '；'.join(dict.fromkeys(value for value in (first, second) if value))


def _positive_match(pattern: str | re.Pattern, text: str) -> re.Match | None:
    compiled = re.compile(pattern, re.IGNORECASE) if isinstance(pattern, str) else pattern
    for match in compiled.finditer(text or ''):
        if not _NEGATION.search((text or '')[max(0, match.start() - 14):match.start()]):
            return match
    return None


def _side(text: str) -> str | None:
    if re.search(r'双眼|双侧|OU\b', text, re.IGNORECASE):
        return 'both'
    left = bool(_EYE_SIDE['left'].search(text))
    right = bool(_EYE_SIDE['right'].search(text))
    if left and right:
        return 'both'
    return 'left' if left else 'right' if right else None


def _measurements(pattern: str, text: str) -> list[float]:
    return [float(match.group(1)) for match in re.finditer(pattern, text or '', re.IGNORECASE)]


def _durations(text: str) -> list[float]:
    results = []
    number = r'(\d+(?:\.\d+)?|一|两|二|三|四|五|六|七|八|九|十|半)'
    for match in re.finditer(rf'(?:病程|持续|始于|发病于|已有|出现)[^，。；,;\n]{{0,8}}?{number}\s*(天|日|周|星期|月|年)', text or ''):
        amount = float(match.group(1)) if match.group(1)[0].isdigit() else _CHINESE_NUMBERS[match.group(1)]
        factor = {'天': 1, '日': 1, '周': 7, '星期': 7, '月': 30, '年': 365}[match.group(2)]
        results.append(amount * factor)
    return results


def _finding(rule_id: str, target_field: str, title: str, detail: str, suggestion: str,
             severity: str | None = None, fields: tuple[str, ...] | None = None) -> dict:
    catalog = next((row for row in QC_RULE_CATALOG if row[0] == rule_id), None)
    involved = fields or (target_field,)
    return {
        'id': rule_id,
        'rule_id': rule_id,
        'section': SECTION_BY_FIELD.get(target_field, 'chief_complaint'),
        'section_label': FIELD_LABELS.get(target_field, '病历资料'),
        'field': target_field,
        'field_label': FIELD_LABELS.get(target_field, '病历资料'),
        'fields': list(involved),
        'locations': [
            {'field_path': field, 'section': SECTION_BY_FIELD.get(field, SECTION_BY_FIELD.get(target_field)),
             'field_label': FIELD_LABELS.get(field, '病历资料')}
            for field in involved
        ],
        'severity': severity or (catalog[2] if catalog else 'Warning'),
        'title': title,
        'detail': detail,
        'suggestion': suggestion,
    }


def detect_emr_conflicts(record: dict, sections: dict | None = None) -> list[dict]:
    """Return stable, field-located findings for deterministic ten-section QC."""
    section_data = sections or {}
    text = {
        field: _text(record, section_data, field)
        for field in SECTION_BY_FIELD
    }
    text['allergy_medication_history'] += '；' + text['history']
    text['present_illness'] += '；' + str(record.get('supplement', '') or '')
    findings: list[dict] = []

    chief_side = _side(text['symptoms'])
    exam_side = _side(text['examination'])
    diagnosis_side = _side(text['disease'])
    orders_side = _side(text['treatment_medical_orders'])
    for rule_id, other_field, other_side, label in (
        ('conflict_laterality_exam', 'examination', exam_side, '专科检查'),
        ('conflict_laterality_diagnosis', 'disease', diagnosis_side, '初步诊断'),
        ('conflict_laterality_orders', 'treatment_medical_orders', orders_side, '治疗医嘱'),
    ):
        if chief_side in {'left', 'right'} and other_side in {'left', 'right'} and chief_side != other_side:
            left_label = '左眼' if chief_side == 'left' else '右眼'
            other_label = '左眼' if other_side == 'left' else '右眼'
            findings.append(_finding(
                rule_id, other_field, f'主诉眼别（{left_label}）与{label}（{other_label}）不一致',
                f'主诉明确记录{left_label}，{label}文本明确记录{other_label}。',
                f'核对左右眼原始资料并修订 {FIELD_LABELS[other_field]}；无法确认时保留待核实标记。',
                fields=('symptoms', other_field),
            ))

    allergy = text['allergy_medication_history']
    orders = text['treatment_medical_orders']
    allergy_rules = (
        ('conflict_allergy_sulfa', r'磺胺[^\n。；]{0,12}过敏|过敏[^\n。；]{0,12}磺胺', r'乙酰唑胺|布林佐胺|多佐胺|磺胺', '磺胺类'),
        ('conflict_allergy_penicillin', r'(?:青霉素|阿莫西林|头孢)[^\n。；]{0,12}过敏|过敏[^\n。；]{0,12}(?:青霉素|阿莫西林|头孢)', r'青霉素|阿莫西林|氨苄西林|哌拉西林|头孢', 'β-内酰胺类'),
        ('conflict_allergy_quinolone', r'(?:左氧氟沙星|莫西沙星|氧氟沙星|喹诺酮|沙星)[^\n。；]{0,12}过敏|过敏[^\n。；]{0,12}(?:左氧氟沙星|莫西沙星|喹诺酮|沙星)', r'左氧氟沙星|莫西沙星|氧氟沙星|加替沙星', '喹诺酮类'),
        ('conflict_allergy_atropine', r'(?:阿托品|托吡卡胺|散瞳)[^\n。；]{0,12}过敏|过敏[^\n。；]{0,12}(?:阿托品|托吡卡胺)', r'阿托品|托吡卡胺|散瞳', '散瞳药物'),
    )
    for rule_id, allergy_pattern, order_pattern, drug_class in allergy_rules:
        if _positive_match(allergy_pattern, allergy) and _positive_match(order_pattern, orders):
            findings.append(_finding(
                rule_id, 'treatment_medical_orders', f'{drug_class}过敏史与医嘱中相关药物同时出现',
                '过敏/用药史与本次治疗医嘱之间存在文本交叉冲突，需要核对过敏信息、药品成分和医嘱来源。',
                '暂停自动归档并请专业人员核实过敏史与药物选择；系统不判断替代药物。',
                fields=('allergy_medication_history', 'treatment_medical_orders'),
            ))

    risk_context = ' '.join((text['symptoms'], text['history'], text['examination'], text['disease']))
    if (_positive_match(r'闭角型青光眼|眼压升高|高眼压', risk_context)
            and _positive_match(r'阿托品|托吡卡胺|散瞳', orders)
            and not re.search(r'慎用|禁忌|避免散瞳|排查前房角后|房角评估后', orders)):
        findings.append(_finding(
            'conflict_iop_mydriasis', 'treatment_medical_orders', '高眼压/闭角相关记录与散瞳医嘱需核对',
            '病历出现高眼压或闭角相关表述，医嘱同时包含散瞳药物，缺少风险评估限定语。',
            '请专业人员核对眼压、房角评估和医嘱适用性后再归档。',
            fields=('examination', 'disease', 'treatment_medical_orders'),
        ))

    if (_positive_match(r'角膜溃疡|角膜上皮缺损|角膜浸润', ' '.join((text['symptoms'], text['examination'], text['disease'])))
            and _positive_match(r'地塞米松|泼尼松|氟米龙|醋酸泼尼松龙|激素滴眼液', orders)):
        findings.append(_finding(
            'conflict_corneal_ulcer_steroid', 'treatment_medical_orders', '角膜溃疡/缺损记录与激素类用药需人工复核',
            '病历同时出现角膜溃疡或上皮缺损表述，以及激素类药物名称。该规则只提示交叉核对，不判定用药适应证。',
            '请眼科专业人员核实角膜感染评估、用药来源和完整医嘱。',
            fields=('examination', 'disease', 'treatment_medical_orders'),
        ))

    if (_positive_match(r'哮喘|支气管痉挛', ' '.join((text['history'], text['allergy_medication_history'])))
            and _positive_match(r'噻吗洛尔|噻吗心安', orders)):
        findings.append(_finding(
            'conflict_asthma_timolol', 'treatment_medical_orders', '呼吸系统病史与噻吗洛尔医嘱需核对',
            '病历记录哮喘/支气管痉挛史，医嘱出现噻吗洛尔名称。',
            '由处方专业人员复核既往病史、药品禁忌说明和医嘱。',
            fields=('history', 'treatment_medical_orders'),
        ))

    age_value = str(record.get('age_text', record.get('age', '')) or '').strip()
    age = int(age_value) if re.fullmatch(r'\d{1,3}', age_value) and int(age_value) <= 120 else None
    if age is not None and age < 18 and _positive_match(r'已婚|育有\d*子|育有\d*女|配偶', text['personal_marital_history']):
        findings.append(_finding(
            'conflict_age_marital', 'personal_marital_history', f'登记年龄（{age} 岁）与婚育史描述需核对',
            '年龄字段与个人史/婚育史中的描述可能不一致。',
            '核对年龄与婚育史原始记录；保留患者自述，不依据自动规则推断身份。',
            fields=('personal_marital_history',),
        ))
    sex = str(record.get('sex', '') or '').strip()
    if sex in {'男', '男性'} and _positive_match(r'妊娠|怀孕|孕\d+周|哺乳期|顺产|剖宫产', text['personal_marital_history'] + ' ' + text['history']):
        findings.append(_finding(
            'conflict_sex_pregnancy', 'personal_marital_history', '性别登记与妊娠/分娩记录需核对',
            '性别字段与个人史/既往史中的妊娠、哺乳或分娩文字同时出现。',
            '核对登记字段或病史主体；考虑性别多样性和代述情况，不自动改写患者信息。',
            fields=('personal_marital_history', 'history'),
        ))
    if (_positive_match(r'否认糖尿病|无糖尿病', text['history'])
            and _positive_match(r'糖尿病视网膜病变|糖网|胰岛素|二甲双胍', ' '.join((text['present_illness'], text['auxiliary_examination'], text['disease'])))):
        findings.append(_finding(
            'conflict_diabetes_history', 'history', '否认糖尿病与糖网/降糖用药记录前后不一致',
            '既往史写明无/否认糖尿病，其他病历字段出现糖尿病视网膜病变或降糖药物名称。',
            '核对病史主体、药物适应证与眼底资料；不要依据药名自动补写诊断。',
            fields=('history', 'present_illness', 'auxiliary_examination', 'disease'),
        ))

    pressure_values = _measurements(r'(?:眼压|IOP)\s*[:：]?\s*(\d{1,3}(?:\.\d+)?)\s*(?:mmhg|毫米汞柱)?', text['examination'])
    if any(value > 21 for value in pressure_values) and _positive_match(r'眼压正常|眼压未见异常', text['examination'] + ' ' + text['disease']):
        findings.append(_finding(
            'conflict_iop_numeric_normal', 'examination', '眼压数值与“眼压正常”文字同时出现',
            '眼压字段含大于 21 mmHg 的数值，同时文本出现“眼压正常/未见异常”。该数值阈值只用于查找录入矛盾。',
            '核对左右眼、单位、测量方式、时间和原始报告，不由系统作诊断判断。',
            fields=('examination', 'disease'),
        ))
    if any(value <= 0 or value > 80 for value in pressure_values):
        findings.append(_finding(
            'conflict_iop_out_of_range', 'examination', '眼压数值疑似录入或单位异常',
            '发现超出 1–80 mmHg 的眼压数值，请与原始检查报告核对。',
            '核实数值、单位、测量方式和左右眼后再保存。',
            fields=('examination',),
        ))

    acuity_values = _measurements(r'(?:视力|VA|BCVA)\s*[:：]?\s*(0?\.\d+|1\.\d+|\d+\/\d+)', text['examination'])
    if any(value <= 0.2 for value in acuity_values) and _positive_match(r'视力正常|视力未见异常', text['examination'] + ' ' + text['disease']):
        findings.append(_finding(
            'conflict_visual_acuity_normal', 'examination', '视力数值与“视力正常”文字同时出现',
            '视力字段含 0.2 或以下的小数数值，同时文本出现“视力正常/未见异常”。需核对视力类型、侧别与文字范围。',
            '核对裸眼/矫正状态、侧别、检查方法和原始结果后修订。',
            fields=('examination', 'disease'),
        ))

    complaint_durations = _durations(text['symptoms'])
    history_durations = _durations(text['present_illness'])
    if complaint_durations and history_durations:
        all_durations = complaint_durations + history_durations
        if min(all_durations) > 0 and max(all_durations) / min(all_durations) >= 4:
            findings.append(_finding(
                'conflict_duration', 'present_illness', '主诉与现病史中的病程时长差异较大',
                '主诉和现病史包含差异较大的明确病程时长，可能描述不同症状，也可能存在录入冲突。',
                '标明各症状分别的起病时间，或核对病程并修订对应字段。',
                fields=('symptoms', 'present_illness'),
            ))

    if (_positive_match(r'未检查|未测量|未進行|未进行(?:任何)?眼科检查', text['examination'])
            and _positive_match(r'(?:眼压|IOP)\s*[:：]?\s*\d|(?:视力|VA)\s*[:：]?\s*\d', text['examination'])):
        findings.append(_finding(
            'conflict_exam_measurement', 'examination', '“未检查”与同字段的定量检查结果并存',
            '检查记录同时出现未检查/未测量文字和视力或眼压数值。',
            '区分已完成与未完成的检查项目，并给每项数值标注日期、侧别和方法。',
            fields=('examination',),
        ))

    follow_up = text['follow_up_plan']
    redflag_cases = (
        ('redflag_sudden_vision_loss', r'突发|突然|骤降|急剧下降|突然看不见', '突发视力改变未记录紧急评估安排', '请补充是否已安排及时线下眼科/急诊评估及时间。', 'symptoms'),
        ('redflag_retinal_detachment', r'幕状遮挡|飞蚊(?:骤增|突然增多)|闪光(?:骤增|突然出现)|视野缺损', '飞蚊/闪光/幕状遮挡未记录眼底急查安排', '请补充眼底周边检查或紧急评估的安排与时间。', 'symptoms'),
        ('redflag_acute_angle_glaucoma', r'眼痛[^。；\n]{0,20}(?:虹视|恶心|呕吐)|(?:虹视|看灯有彩虹圈)[^。；\n]{0,20}(?:眼痛|头痛)', '眼痛伴虹视/恶心的记录未注明紧急评估安排', '请补充眼压/房角专业评估或急诊安排。', 'symptoms'),
        ('redflag_chemical_injury', r'化学(?:品|物|液体)?(?:入眼|溅入|暴露)|酸碱(?:入眼|灼伤)', '化学眼暴露未记录紧急眼科评估安排', '请记录暴露物、时间和已经安排的紧急专业评估。', 'present_illness'),
        ('redflag_open_globe', r'眼球开放伤|眼球穿通伤|眼球破裂|穿透伤|锐器伤入眼', '开放伤/穿透伤疑点未记录紧急转诊安排', '请记录紧急眼科/急诊转诊安排和时间。', 'present_illness'),
    )
    symptom_source_by_field = {
        'symptoms': text['symptoms'],
        'present_illness': text['present_illness'],
    }
    for rule_id, pattern, title, suggestion, source_field in redflag_cases:
        if _positive_match(pattern, symptom_source_by_field[source_field]) and not _URGENT_PLAN.search(follow_up + ' ' + orders):
            findings.append(_finding(
                rule_id, 'follow_up_plan', title,
                '症状/病程字段包含急症相关描述，但治疗医嘱和随访计划未检出明确的及时专业评估安排。',
                suggestion, fields=(source_field, 'follow_up_plan'),
            ))

    ulcer_context = ' '.join((text['symptoms'], text['examination'], text['disease']))
    if (_positive_match(r'角膜溃疡|角膜浸润', ulcer_context)
            and not re.search(r'复查|随访|转诊|专科评估|眼科评估', follow_up + ' ' + orders)):
        findings.append(_finding(
            'redflag_corneal_ulcer', 'follow_up_plan', '角膜溃疡记录缺少专科评估或复查安排',
            '病历出现角膜溃疡/浸润描述，但未检出复查、随访或专科评估计划。',
            '补充已决定的复核安排、责任人和时间；不自动生成治疗方案。',
            fields=('examination', 'disease', 'follow_up_plan'),
        ))

    if (_positive_match(r'隐形眼镜|角膜接触镜', text['history'] + ' ' + text['symptoms'])
            and _positive_match(r'眼红|结膜充血|紅眼', text['symptoms'] + ' ' + text['examination'])
            and not re.search(r'裂隙灯|角膜染色|角膜上皮|角膜透明', text['examination'])):
        findings.append(_finding(
            'redflag_contact_lens_red_eye', 'examination', '隐形眼镜使用伴红眼但未记录角膜检查',
            '病历记载隐形眼镜/角膜接触镜使用和眼红，未检出角膜或裂隙灯检查记录。',
            '补充已完成的角膜检查结果；若尚未检查，应保持未检查状态并由专业人员安排评估。',
            fields=('history', 'symptoms', 'examination'),
        ))

    diagnosis = text['disease']
    examination = text['examination'] + ' ' + text['auxiliary_examination']
    if _positive_match(r'青光眼|高眼压', diagnosis) and not re.search(r'眼压|IOP|视野|视盘|杯盘比', examination):
        findings.append(_finding(
            'missing_glaucoma_measurements', 'examination', '青光眼相关评估缺少眼压/视野/视盘检查记录',
            '诊断/评估字段提到青光眼或高眼压，但检查字段未检出对应检查名称。',
            '注明已经完成的检查或尚待补充的项目，不推断检查结果。',
            fields=('disease', 'examination'),
        ))
    if _positive_match(r'白内障', diagnosis) and not re.search(r'视力|VA|BCVA', examination):
        findings.append(_finding(
            'missing_cataract_visual_acuity', 'examination', '白内障相关评估未检出视力记录',
            '诊断/评估字段包含白内障，但检查字段未检出视力测量。',
            '补充已完成的左右眼裸眼/矫正视力，或标明尚未检查。',
            fields=('disease', 'examination'),
        ))
    if _positive_match(r'黄斑|视物变形|中心暗点|黄斑变性', diagnosis + ' ' + text['symptoms']) and not re.search(r'OCT|光学相干断层|眼底', examination, re.IGNORECASE):
        findings.append(_finding(
            'missing_macular_oct', 'auxiliary_examination', '黄斑相关记录未检出 OCT/眼底影像检查',
            '黄斑症状/评估字段提到黄斑相关问题，但检查字段未检出 OCT 或眼底检查名称。',
            '标注既有 OCT/眼底资料或尚未完成的检查，不自动补造结果。',
            fields=('symptoms', 'disease', 'auxiliary_examination'),
        ))
    if _positive_match(r'糖尿病视网膜病变|糖网', diagnosis) and not re.search(r'眼底|视网膜|OCT|散瞳', examination, re.IGNORECASE):
        findings.append(_finding(
            'missing_diabetic_retina_exam', 'auxiliary_examination', '糖尿病视网膜病变评估未检出眼底检查记录',
            '诊断字段包含糖尿病视网膜病变，但检查字段未检出眼底、视网膜或影像项目。',
            '注明已完成检查及日期，或记录待完成项目。',
            fields=('disease', 'auxiliary_examination'),
        ))
    if _positive_match(r'葡萄膜炎|虹膜炎|虹膜睫状体炎', diagnosis) and not re.search(r'裂隙灯|前房细胞|前房闪辉', examination):
        findings.append(_finding(
            'missing_uveitis_slit_lamp', 'examination', '葡萄膜炎相关记录未检出裂隙灯/前房检查',
            '评估字段出现葡萄膜炎相关词语，但检查字段未检出裂隙灯或前房体征记录。',
            '补充已完成的前节检查与日期，或注明待检查。',
            fields=('disease', 'examination'),
        ))
    if (_positive_match(r'飞蚊|眼前黑影|闪光感|闪光', text['symptoms'])
            and not re.search(r'散瞳眼底|眼底周边|周边视网膜|眼底检查', examination + ' ' + text['follow_up_plan'])):
        findings.append(_finding(
            'missing_floaters_fundus_exam', 'examination', '飞蚊/闪光记录未检出眼底周边检查安排',
            '主诉出现飞蚊/闪光表现，但检查和随访字段未检出眼底周边评估记录。',
            '补充已经完成或计划进行的眼底周边评估及时间。',
            fields=('symptoms', 'examination', 'follow_up_plan'),
        ))

    if (_positive_match(r'眼外伤|眼球钝挫伤|眼内异物|锐器伤|眼球破裂|穿透伤', ' '.join((text['symptoms'], text['present_illness'], text['disease'])))
            and not re.search(r'急诊|急查|立即|转诊|眼科评估|复查', follow_up + ' ' + orders)):
        findings.append(_finding(
            'redflag_trauma_followup', 'follow_up_plan', '眼外伤相关记录未检出专科复核或转诊安排',
            '病历出现眼外伤/眼内异物相关表述，但医嘱和随访计划未检出专业复核安排。',
            '补充已经决定的专业评估/转诊安排和时间。',
            fields=('symptoms', 'present_illness', 'disease', 'follow_up_plan'),
        ))

    return findings
