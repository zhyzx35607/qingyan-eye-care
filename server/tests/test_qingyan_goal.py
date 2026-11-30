"""Acceptance coverage for the expanded ophthalmology backend."""
from __future__ import annotations

import re

import pytest
from fastapi.testclient import TestClient

from server.benchmarks.run_qc_eval import evaluate, load_dataset
from server.clinical_knowledge import extract_phenotypes
from server.emr_qc import FIELD_LABELS, QC_RULE_CATALOG, SECTION_BY_FIELD, detect_emr_conflicts
from server.main import create_app
from server.ophthalmology import DISEASE_CARDS, PHENOTYPE_CATALOG
from server.ophthalmology.timeline import build_patient_timelines, extract_visit_measurements
from server.services import Settings


@pytest.fixture
def client(tmp_path):
    settings = Settings(
        database_path=str(tmp_path / 'qingyan-goal.sqlite3'),
        upload_dir=str(tmp_path / 'uploads'),
    )
    with TestClient(create_app(settings)) as test_client:
        yield test_client


def auth(client: TestClient, username: str = 'student', password: str = 'Demo@2026') -> dict[str, str]:
    response = client.post('/api/auth/login', json={'username': username, 'password': password})
    assert response.status_code == 200, response.text
    return {'Authorization': f'Bearer {response.json()["token"]}'}


def register_other_account(client: TestClient) -> dict[str, str]:
    response = client.post('/api/auth/register', json={
        'username': 'qingyan_private', 'password': 'Strong@123', 'name': '合成账户',
        'phone': '13912345678', 'role': 'patient',
    })
    assert response.status_code == 201, response.text
    return {'Authorization': f'Bearer {response.json()["token"]}'}


def create_case(client: TestClient, headers: dict[str, str], *, name: str, examination: str,
                symptoms: str = '双眼不适两天') -> dict:
    response = client.post('/api/cases', headers=headers, json={
        'patient_name': name, 'age': 28, 'sex': '未知', 'symptoms': symptoms,
        'history': '合成测试资料', 'examination': examination, 'image_ids': [],
    })
    assert response.status_code == 201, response.text
    return response.json()


def test_knowledge_endpoint_publishes_required_catalog_sizes_and_filtering(client):
    headers = auth(client)
    response = client.get('/api/ophthalmology/knowledge', headers=headers)
    assert response.status_code == 200, response.text
    data = response.json()
    assert len(data['phenotypes']) >= 139
    assert len({item['hpo_id'] for item in data['phenotypes']}) == len(data['phenotypes'])
    assert len(data['disease_cards']) >= 36
    assert '不是个体诊断' in data['notice']

    category = data['phenotypes'][0]['category']
    filtered = client.get('/api/ophthalmology/knowledge', headers=headers, params={'category': category})
    assert filtered.status_code == 200, filtered.text
    filtered_data = filtered.json()
    assert filtered_data['phenotypes']
    assert all(item['category'] == category for item in filtered_data['phenotypes'])
    assert all(item['category'] == category for item in filtered_data['disease_cards'])


@pytest.mark.parametrize('phenotype', PHENOTYPE_CATALOG, ids=lambda item: item['hpo_id'])
def test_each_hpo_entry_maps_english_and_chinese_terms(phenotype):
    assert re.fullmatch(r'HP:\d{7}', phenotype['hpo_id'])
    assert phenotype['label'].strip()
    assert phenotype['english_name'].strip()
    assert phenotype['label'] in phenotype['synonyms']
    assert phenotype['english_name'] in phenotype['synonyms']
    assert phenotype['source'] == 'Human Phenotype Ontology (HPO)'
    assert phenotype['source_url'].startswith('https://')

    for query in (phenotype['label'], phenotype['english_name']):
        matches = extract_phenotypes(query)
        assert any(item['hpo_id'] == phenotype['hpo_id'] for item in matches), query


def test_hpo_catalog_covers_all_eight_ophthalmology_subspecialties():
    categories = {item['category'] for item in PHENOTYPE_CATALOG}
    assert len(PHENOTYPE_CATALOG) >= 139
    assert len({item['hpo_id'] for item in PHENOTYPE_CATALOG}) >= 139
    assert len(categories) >= 8


@pytest.mark.parametrize('card', DISEASE_CARDS, ids=lambda item: item['id'])
def test_each_knowledge_card_has_educational_summary_red_flags_and_documentation_focus(card):
    assert card['id'].strip()
    assert card['title'].strip()
    assert card['category'].strip()
    assert card['summary'].strip()
    assert card['red_flags'].strip()
    assert card['documentation_focus'].strip()
    assert '合成摘要' in card['source_basis']
    assert '不用于个体确诊' in card['notice']


EXPECTED_RULE_LOCATIONS = {
    'conflict_laterality_exam': ('examination', ('symptoms', 'examination')),
    'conflict_laterality_diagnosis': ('disease', ('symptoms', 'disease')),
    'conflict_laterality_orders': ('treatment_medical_orders', ('symptoms', 'treatment_medical_orders')),
    'conflict_allergy_sulfa': ('treatment_medical_orders', ('allergy_medication_history', 'treatment_medical_orders')),
    'conflict_allergy_penicillin': ('treatment_medical_orders', ('allergy_medication_history', 'treatment_medical_orders')),
    'conflict_allergy_quinolone': ('treatment_medical_orders', ('allergy_medication_history', 'treatment_medical_orders')),
    'conflict_allergy_atropine': ('treatment_medical_orders', ('allergy_medication_history', 'treatment_medical_orders')),
    'conflict_iop_mydriasis': ('treatment_medical_orders', ('examination', 'disease', 'treatment_medical_orders')),
    'conflict_corneal_ulcer_steroid': ('treatment_medical_orders', ('examination', 'disease', 'treatment_medical_orders')),
    'conflict_asthma_timolol': ('treatment_medical_orders', ('history', 'treatment_medical_orders')),
    'conflict_age_marital': ('personal_marital_history', ('personal_marital_history',)),
    'conflict_sex_pregnancy': ('personal_marital_history', ('personal_marital_history', 'history')),
    'conflict_diabetes_history': ('history', ('history', 'present_illness', 'auxiliary_examination', 'disease')),
    'conflict_iop_numeric_normal': ('examination', ('examination', 'disease')),
    'conflict_iop_out_of_range': ('examination', ('examination',)),
    'conflict_visual_acuity_normal': ('examination', ('examination', 'disease')),
    'conflict_duration': ('present_illness', ('symptoms', 'present_illness')),
    'conflict_exam_measurement': ('examination', ('examination',)),
    'redflag_sudden_vision_loss': ('follow_up_plan', ('symptoms', 'follow_up_plan')),
    'redflag_retinal_detachment': ('follow_up_plan', ('symptoms', 'follow_up_plan')),
    'redflag_acute_angle_glaucoma': ('follow_up_plan', ('symptoms', 'follow_up_plan')),
    'redflag_chemical_injury': ('follow_up_plan', ('present_illness', 'follow_up_plan')),
    'redflag_open_globe': ('follow_up_plan', ('present_illness', 'follow_up_plan')),
    'redflag_corneal_ulcer': ('follow_up_plan', ('examination', 'disease', 'follow_up_plan')),
    'redflag_contact_lens_red_eye': ('examination', ('history', 'symptoms', 'examination')),
    'missing_glaucoma_measurements': ('examination', ('disease', 'examination')),
    'missing_cataract_visual_acuity': ('examination', ('disease', 'examination')),
    'missing_macular_oct': ('auxiliary_examination', ('symptoms', 'disease', 'auxiliary_examination')),
    'missing_diabetic_retina_exam': ('auxiliary_examination', ('disease', 'auxiliary_examination')),
    'missing_uveitis_slit_lamp': ('examination', ('disease', 'examination')),
    'missing_floaters_fundus_exam': ('examination', ('symptoms', 'examination', 'follow_up_plan')),
    'redflag_trauma_followup': ('follow_up_plan', ('symptoms', 'present_illness', 'disease', 'follow_up_plan')),
}
BENCHMARK_RECORDS = load_dataset()


@pytest.mark.parametrize('rule_id,title,severity', QC_RULE_CATALOG, ids=lambda row: row if isinstance(row, str) else None)
def test_each_qc_rule_reports_expected_field_locations_and_severity(rule_id, title, severity):
    expected_field, expected_fields = EXPECTED_RULE_LOCATIONS[rule_id]
    case = next((item for item in BENCHMARK_RECORDS if rule_id in item['expected_conflicts']), None)
    assert case is not None, f'benchmark must exercise {rule_id}'

    finding = next((item for item in detect_emr_conflicts(case['record']) if item['rule_id'] == rule_id), None)
    assert finding is not None, rule_id
    assert finding['severity'] == severity
    assert finding['field'] == expected_field
    assert finding['section'] == SECTION_BY_FIELD[expected_field]
    assert finding['field_label'] == FIELD_LABELS[expected_field]
    assert finding['title'] and finding['detail'] and finding['suggestion']
    assert set(finding['fields']) == set(expected_fields)
    assert {location['field_path'] for location in finding['locations']} == set(expected_fields)
    for location in finding['locations']:
        field = location['field_path']
        assert location['section'] == SECTION_BY_FIELD[field]
        assert location['field_label'] == FIELD_LABELS[field]


def test_complete_200_case_benchmark_meets_precision_recall_gate():
    result = evaluate(BENCHMARK_RECORDS)
    assert result['total_cases'] == 200
    assert result['compliant_cases'] == 100
    assert result['adversarial_cases'] == 100
    assert result['rule_count'] == 32
    assert result['precision'] >= 0.95
    assert result['recall'] >= 0.95
    assert result['f1'] >= 0.95
    assert len(result['per_case']) == 200
    assert sum(result['confusion'].values()) == 200 * 32
    assert len(result['rule_rows']) == 32


@pytest.mark.parametrize('examination,expected', [
    ('左眼视力 0.5；右眼眼压 19 mmHg', {
        'visual_acuity_decimal': {'left': 0.5}, 'iop_mm_hg': {'right': 19.0},
    }),
    ('OD 视力：0.8，OS IOP：17；OS BCVA 1.0', {
        'visual_acuity_decimal': {'right': 0.8, 'left': 1.0}, 'iop_mm_hg': {'left': 17.0},
    }),
    ('未标注视力 0.6；左眼眼压 0；右眼眼压 81；双眼视力 3.0', {
        'visual_acuity_decimal': {}, 'iop_mm_hg': {},
    }),
])
def test_timeline_parser_uses_only_explicit_plausible_side_labelled_measurements(examination, expected):
    parsed = extract_visit_measurements(examination)
    assert parsed['visual_acuity_decimal'] == expected['visual_acuity_decimal']
    assert parsed['iop_mm_hg'] == expected['iop_mm_hg']
    assert parsed['source_field'] == 'examination'


def test_timeline_groups_visits_in_date_order_and_filters_owner_data():
    cases = [
        {'id': 'older', 'patient_name': 'Synthetic A', 'created_at': '2026-01-01',
         'examination': '左眼视力 0.5；左眼眼压 18'},
        {'id': 'newer', 'patient_name': 'Synthetic A', 'created_at': '2026-02-01',
         'examination': '左眼视力 0.7；左眼眼压 16'},
        {'id': 'other', 'patient_name': 'Synthetic B', 'created_at': '2026-03-01',
         'examination': '右眼视力 0.8；右眼眼压 17'},
    ]
    all_patients = build_patient_timelines(cases)
    assert {item['patient_name'] for item in all_patients['patients']} == {'Synthetic A', 'Synthetic B'}
    series = build_patient_timelines(cases, patient_name='synthetic a')['patients']
    assert len(series) == 1
    assert [visit['case_id'] for visit in series[0]['visits']] == ['older', 'newer']
    assert [visit['measurements']['visual_acuity_decimal']['left'] for visit in series[0]['visits']] == [0.5, 0.7]


def test_timeline_api_is_account_scoped_and_exposes_only_owned_cases(client):
    first = auth(client)
    case = create_case(client, first, name='Trend Synthetic', examination='左眼视力 0.6；左眼眼压 17')
    response = client.get('/api/timeline', headers=first, params={'patient_name': 'Trend Synthetic'})
    assert response.status_code == 200, response.text
    series = response.json()['patients']
    assert len(series) == 1 and series[0]['patient_name'] == 'Trend Synthetic'
    assert series[0]['visits'][0]['case_id'] == case['id']
    assert series[0]['visits'][0]['measurements']['visual_acuity_decimal'] == {'left': 0.6}

    second = register_other_account(client)
    hidden = client.get('/api/timeline', headers=second, params={'patient_name': 'Trend Synthetic'})
    assert hidden.status_code == 200 and hidden.json()['patients'] == []
    assert client.get(f'/api/cases/{case["id"]}/history', headers=second).status_code == 404


def test_draft_history_preserves_versions_and_is_owner_scoped(client):
    owner = auth(client)
    created = client.post('/api/drafts', headers=owner, json={
        'patient_name': 'Draft Synthetic', 'symptoms': '初始主诉', 'supplement': 'v1',
    })
    assert created.status_code == 201, created.text
    draft = created.json()
    path = f'/api/drafts/{draft["id"]}'

    second = client.patch(path, headers=owner, json={
        'version': 1, 'patient_name': 'Draft Synthetic', 'symptoms': '更新主诉', 'supplement': 'v2',
    })
    assert second.status_code == 200, second.text
    third = client.patch(path, headers=owner, json={
        'version': 2, 'patient_name': 'Draft Synthetic', 'symptoms': '更新主诉', 'supplement': 'v3',
    })
    assert third.status_code == 200, third.text

    history_response = client.get(f'{path}/history', headers=owner)
    assert history_response.status_code == 200, history_response.text
    history = history_response.json()
    assert history['current_version'] == 3
    assert [item['version'] for item in history['versions']] == [1, 2, 3]
    assert [item['data']['supplement'] for item in history['versions']] == ['v1', 'v2', 'v3']
    assert history['versions'][0]['changes'] == []
    change = next(item for item in history['versions'][1]['changes'] if item['field'] == 'symptoms')
    assert (change['before'], change['after']) == ('初始主诉', '更新主诉')

    other = register_other_account(client)
    assert client.get(f'{path}/history').status_code == 401
    assert client.get(f'{path}/history', headers=other).status_code == 404


def test_case_history_tracks_report_snapshots_and_owner_isolation(client):
    owner = auth(client)
    case = create_case(client, owner, name='History Synthetic', examination='双眼视力 0.8')
    first = client.post(f'/api/cases/{case["id"]}/report', headers=owner, json={'supplement': '首版补充', 'disease': '待复核'})
    second = client.post(f'/api/cases/{case["id"]}/report', headers=owner, json={'supplement': '第二版补充', 'disease': '待复核'})
    assert first.status_code == 201, first.text
    assert second.status_code == 201, second.text

    response = client.get(f'/api/cases/{case["id"]}/history', headers=owner)
    assert response.status_code == 200, response.text
    versions = response.json()['versions']
    assert [item['report_id'] for item in versions] == [first.json()['id'], second.json()['id']]
    assert all(item['snapshot_available'] for item in versions)
    assert versions[0]['changes_from_previous'] == []
    supplement_change = next(item for item in versions[1]['changes_from_previous'] if item['field'] == 'supplement')
    assert (supplement_change['before'], supplement_change['after']) == ('首版补充', '第二版补充')

    other = register_other_account(client)
    assert client.get(f'/api/cases/{case["id"]}/history', headers=other).status_code == 404


def test_html_and_pdf_exports_escape_untrusted_text_and_set_safe_headers(client):
    owner = auth(client)
    case = create_case(
        client, owner, name='Synthetic <script>alert(1)</script>',
        examination='未检查', symptoms='眼部不适 <img src=x onerror=alert(2)>',
    )
    report = client.post(f'/api/cases/{case["id"]}/report', headers=owner, json={'supplement': '资料整理', 'disease': '待评估'})
    assert report.status_code == 201, report.text
    report_id = report.json()['id']

    html_response = client.get(f'/api/reports/{report_id}/export?format=html', headers=owner)
    assert html_response.status_code == 200
    assert html_response.headers['content-type'].startswith('text/html')
    assert html_response.headers['x-content-type-options'] == 'nosniff'
    assert "default-src 'none'" in html_response.headers['content-security-policy']
    assert '&lt;script&gt;alert(1)&lt;/script&gt;' in html_response.text
    assert '&lt;img src=x onerror=alert(2)&gt;' in html_response.text
    assert '<script>alert(1)</script>' not in html_response.text
    assert '<img src=x onerror=alert(2)>' not in html_response.text

    pdf_response = client.get(f'/api/reports/{report_id}/export?format=pdf', headers=owner)
    assert pdf_response.status_code == 200
    assert pdf_response.headers['content-type'].startswith('application/pdf')
    assert pdf_response.headers['x-content-type-options'] == 'nosniff'
    assert pdf_response.content.startswith(b'%PDF-')
    assert not any(token in pdf_response.content for token in (b'/JavaScript', b'/OpenAction', b'/Launch', b'/EmbeddedFiles'))

    other = register_other_account(client)
    assert client.get(f'/api/reports/{report_id}/export?format=html', headers=other).status_code == 404


def test_demo_reset_removes_only_demo_account_data_and_sessions(client):
    demo = auth(client)
    demo_case = create_case(client, demo, name='Demo Reset Synthetic', examination='未检查')
    private = register_other_account(client)
    private_case = create_case(client, private, name='Private Reset Synthetic', examination='未检查')

    old_upload_paths = client.app.state.db.reset_demo()
    assert old_upload_paths == []
    assert client.get('/api/cases', headers=demo).status_code == 401
    assert client.get('/api/cases', headers=private).status_code == 200
    assert any(item['id'] == private_case['id'] for item in client.get('/api/cases', headers=private).json())
    assert client.get(f'/api/cases/{private_case["id"]}', headers=private).status_code == 200

    demo_after_reset = auth(client)
    remaining_demo_cases = client.get('/api/cases', headers=demo_after_reset).json()
    assert all(item['id'] != demo_case['id'] for item in remaining_demo_cases)
    assert len(remaining_demo_cases) == 1
    assert remaining_demo_cases[0]['patient_name'] == '合成演示样例'


def test_static_web_and_api_share_one_origin(tmp_path, monkeypatch):
    static_dir = tmp_path / 'web'
    static_dir.mkdir()
    (static_dir / 'index.html').write_text('<!doctype html><title>Qingyan synthetic web</title>', encoding='utf-8')
    monkeypatch.setenv('STATIC_DIR', str(static_dir))
    settings = Settings(
        database_path=str(tmp_path / 'single-origin.sqlite3'),
        upload_dir=str(tmp_path / 'single-origin-uploads'),
    )
    with TestClient(create_app(settings)) as client:
        page = client.get('/')
        assert page.status_code == 200
        assert '<title>Qingyan synthetic web</title>' in page.text
        assert client.get('/health').status_code == 200
