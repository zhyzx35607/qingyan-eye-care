"""Tests for DeepThought streaming, guided follow-ups, HPO extraction, BM25 references,
multi-role voice consultation summary, and 10-section EMR contradiction confirmation.
"""
from __future__ import annotations

import json

import httpx
import pytest
from fastapi.testclient import TestClient

from server import services
from server.agent_provider import LEGACY_SECTION_NAMES, SECTION_NAMES, validate_sections
from server.main import create_app
from server.services import Settings
from server.tests.test_agent import auth, create, record, to_review


@pytest.fixture
def client(tmp_path):
    settings = Settings(database_path=str(tmp_path / 'upgrades.sqlite3'), upload_dir=str(tmp_path / 'uploads'))
    with TestClient(create_app(settings)) as value:
        yield value


def test_chat_deep_thought_demo_and_guided_followups(client):
    headers = auth(client)
    token = headers['Authorization'][7:]
    conv = client.post('/api/conversations', headers=headers, json={'title': '深度思考测试'}).json()

    with client.websocket_connect(f'/api/ws/chat?token={token}&conversation_id={conv["id"]}') as ws:
        ws.send_json({'text': '最近右眼视物变形且眼前有飞蚊飘动', 'image_ids': [], 'thinking_enabled': True})
        deltas = []
        done_event = None
        while True:
            event = ws.receive_json()
            assert event['type'] != 'error', event
            if event['type'] == 'done':
                done_event = event
                break
            deltas.append(event['text'])

    full = ''.join(deltas)
    assert '<thinking>' in full and '</thinking>' in full
    assert 'HP:0012508' in full or 'HP:0100832' in full
    assert done_event['mode'] == 'demo'
    assert 1 <= len(done_event['follow_up_suggestions']) <= 3
    assert any(p['hpo_id'] == 'HP:0012508' for p in done_event['phenotypes'])


def test_chat_live_reasoning_content_wraps_in_thinking_tags(client, monkeypatch):
    headers = auth(client)
    token = headers['Authorization'][7:]
    client.patch(
        '/api/settings/model',
        headers=headers,
        json={'source': 'custom', 'base_url': 'https://provider.invalid/v1', 'model': 'reasoner', 'api_key': 'k'},
    )

    def handler(_request):
        chunks = [
            {'choices': [{'delta': {'reasoning_content': '先核对眼别与黄斑症状。'}, 'finish_reason': None}]},
            {'choices': [{'delta': {'content': '请进一步描述视物变形持续时间。'}, 'finish_reason': 'stop'}]},
        ]
        body = ''.join('data: ' + json.dumps(c) + '\n\n' for c in chunks) + 'data: [DONE]\n\n'
        return httpx.Response(200, text=body)

    original = services.httpx.AsyncClient
    monkeypatch.setattr(services.httpx, 'AsyncClient', lambda **kw: original(transport=httpx.MockTransport(handler), **kw))

    conv = client.post('/api/conversations', headers=headers, json={}).json()
    with client.websocket_connect(f'/api/ws/chat?token={token}&conversation_id={conv["id"]}') as ws:
        ws.send_json({'text': '左眼看直线弯曲', 'image_ids': [], 'thinking_enabled': True, 'guided_followups': True})
        deltas = []
        done_event = None
        while True:
            ev = ws.receive_json()
            if ev['type'] == 'done':
                done_event = ev
                break
            deltas.append(ev['text'])

    full = ''.join(deltas)
    assert full == '<thinking>\n先核对眼别与黄斑症状。\n</thinking>\n\n请进一步描述视物变形持续时间。'
    assert done_event['mode'] == 'live'
    assert 1 <= len(done_event['follow_up_suggestions']) <= 3


def test_hpo_extraction_handles_negation_and_numeric_iop(client):
    headers = auth(client)
    resp = client.post(
        '/api/phenotypes/extract',
        headers=headers,
        json={'text': '右眼视物变形两天，否认飞蚊症，自测眼压 28 mmHg 伴畏光。'},
    )
    assert resp.status_code == 200, resp.text
    data = resp.json()
    hpo_ids = {p['hpo_id'] for p in data['phenotypes']}
    assert 'HP:0012508' in hpo_ids
    assert 'HP:0007906' in hpo_ids
    assert 'HP:0000613' in hpo_ids
    assert 'HP:0100832' not in hpo_ids  # negated
    assert data['keywords']


def test_bm25_reference_search_returns_graded_curated_entries_without_fake_dois(client):
    headers = auth(client)
    resp = client.post(
        '/api/references/search',
        headers=headers,
        json={'query': '青光眼 眼压升高 视野缺损', 'limit': 3},
    )
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert data['items']
    assert data['items'][0]['id'] == 'nei-glaucoma-01'
    assert data['items'][0]['evidence_grade'] == '高'
    assert '青光眼' in data['summary']
    for item in data['items']:
        assert 'doi' not in item
    empty = client.post('/api/references/search', headers=headers, json={'query': 'zzzzzxxyy'}).json()
    assert empty['items'] == []


def test_multirole_voice_consultation_summary_and_isolation(client):
    headers = auth(client)
    other = auth(client, another=True)
    resp = client.post(
        '/api/consultations/summarize',
        headers=headers,
        json={
            'title': '模拟多角色门诊记录',
            'patient': {'patient_name': '合成测试患者', 'age_text': '64', 'sex': '男', 'chief_complaint': '左眼视物变形一周'},
            'segments': [
                {'speaker': 'doctor', 'role': 'doctor', 'text': '请问左眼看门框直线变形有多久了？有没有测过眼压和黄斑OCT？', 'begin_ms': 0, 'end_ms': 3500},
                {'speaker': 'patient', 'role': 'patient', 'text': '大概三四天吧，我以前没啥糖尿病，就是左眼模糊。', 'begin_ms': 3600, 'end_ms': 7200},
                {'speaker': 'family', 'role': 'family', 'text': '不对，他记错了！其实早就有了，去年体检血糖就高，还偷偷停了降糖药，我不同意拖着不查眼底。', 'begin_ms': 7300, 'end_ms': 12500},
            ],
        },
    )
    assert resp.status_code == 201, resp.text
    doc = resp.json()
    assert doc['mode'] == 'demo'
    assert doc['role_summary']['has_third_party'] is True
    assert doc['role_summary']['dissent_count'] >= 1
    assert any(k['term'] == '视物变形' for k in doc['keywords'])
    assert doc['discussion'] and doc['conclusions'] and doc['to_do_items']
    assert doc['suggested_draft']['personal_marital_history']
    assert doc['suggested_draft']['treatment_medical_orders']

    listed = client.get('/api/consultations', headers=headers).json()
    assert len(listed) == 1 and listed[0]['has_dissent'] is True
    assert client.get('/api/consultations', headers=other).json() == []
    assert client.get(f'/api/consultations/{doc["id"]}', headers=other).status_code == 404
    assert client.delete(f'/api/consultations/{doc["id"]}', headers=headers).status_code == 200
    assert client.get(f'/api/consultations/{doc["id"]}', headers=headers).status_code == 404


def test_ten_section_emr_conflict_detection_and_per_item_confirmation(client):
    headers = auth(client)
    conflicting_record = record(
        age_text='14',
        symptoms='左眼视物模糊三天',
        examination='右眼视力 0.5，右眼眼压 16 mmHg，裂隙灯未见明显异常',
        personal_marital_history='已婚，育有1子，长期熬夜看手机',
        allergy_medication_history='磺胺类药物过敏',
        treatment_medical_orders='建议考虑口服乙酰唑胺片降眼压（待核对）',
    )
    run = to_review(client, headers, create(client, headers, conflicting_record))
    assert run['status'] == 'waiting_review'
    sections = run['artifact']['sections']
    assert set(sections.keys()) == set(SECTION_NAMES)

    conflicts = run['artifact']['quality']['conflicts']
    conflict_ids = {c['id'] for c in conflicts}
    assert 'conflict_laterality_exam' in conflict_ids
    assert 'conflict_allergy_sulfa' in conflict_ids
    assert 'conflict_age_marital' in conflict_ids
    assert run['artifact']['quality']['unconfirmed_conflict_count'] == len(conflicts)

    # Confirming without acknowledging all conflicts is rejected with 409
    blocked = client.post(
        f'/api/agent/runs/{run["id"]}/confirm',
        headers=headers,
        json={'version': run['version'], 'draft_hash': run['draft_hash']},
    )
    assert blocked.status_code == 409

    # Confirming with partial conflict IDs is still rejected
    partial = client.post(
        f'/api/agent/runs/{run["id"]}/confirm',
        headers=headers,
        json={
            'version': run['version'],
            'draft_hash': run['draft_hash'],
            'confirmed_conflicts': ['conflict_laterality_exam'],
        },
    )
    assert partial.status_code == 409

    # Save confirmation markers via draft edit, then archive
    edited = client.patch(
        f'/api/agent/runs/{run["id"]}/draft',
        headers=headers,
        json={
            'version': run['version'],
            'sections': sections,
            'confirmed_conflicts': list(conflict_ids),
        },
    )
    assert edited.status_code == 200
    edited_run = edited.json()
    assert edited_run['artifact']['quality']['unconfirmed_conflict_count'] == 0

    confirmed = client.post(
        f'/api/agent/runs/{run["id"]}/confirm',
        headers=headers,
        json={'version': edited_run['version'], 'draft_hash': edited_run['draft_hash']},
    )
    assert confirmed.status_code == 200
    done = confirmed.json()
    assert done['status'] == 'completed'
    report = client.get('/api/reports/' + done['report_id'], headers=headers).json()
    assert '医师已确认' in report['markdown']
    assert set(report['confirmed_conflicts']) == conflict_ids


def test_legacy_six_section_payload_compatibility():
    legacy = {name: f'{name}内容' for name in LEGACY_SECTION_NAMES}
    normalized = validate_sections(legacy)
    assert set(normalized.keys()) == set(SECTION_NAMES)
    assert normalized['past_history'] == 'history内容'
    assert normalized['ophthalmic_examination'] == 'examination内容'
    assert normalized['preliminary_diagnosis'] == 'assessment内容'
    assert normalized['follow_up_plan'] == 'follow_up内容'
    assert normalized['personal_marital_history']
    assert normalized['treatment_medical_orders']
