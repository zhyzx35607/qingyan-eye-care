import io
import json
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from PIL import Image

from server.database import digest
from server.main import create_app
from server.services import Settings


@pytest.fixture
def client(tmp_path):
    settings = Settings(database_path=str(tmp_path / 'records.sqlite3'), upload_dir=str(tmp_path / 'uploads'))
    with TestClient(create_app(settings)) as client:
        yield client


def auth(client):
    result = client.post('/api/auth/login', json={'username': 'student', 'password': 'Demo@2026'})
    assert result.status_code == 200
    return {'Authorization': 'Bearer ' + result.json()['token']}


def other_auth(client):
    result = client.post('/api/auth/register', json={'username': 'another', 'password': 'Strong@123',
        'name': '另一账户', 'phone': '13900000000', 'role': 'patient'})
    assert result.status_code == 201
    return {'Authorization': 'Bearer ' + result.json()['token']}


def upload(client, headers):
    content = io.BytesIO()
    Image.new('RGB', (32, 24), (100, 30, 10)).save(content, 'PNG')
    result = client.post('/api/uploads', headers=headers, data={'modality': 'fundus'},
        files={'file': ('fundus.png', content.getvalue(), 'image/png')})
    assert result.status_code == 201, result.text
    return result.json()


def case(client, headers, image_ids=None, analyze=False):
    result = client.post('/api/cases', headers=headers, json={'patient_name': '测试患者', 'age': 25,
        'sex': '女', 'symptoms': '双眼不适', 'history': '无', 'examination': '未检查',
        'image_ids': image_ids or []})
    assert result.status_code == 201, result.text
    value = result.json()
    if analyze:
        analysis = client.post(f'/api/cases/{value["id"]}/analyze', headers=headers, json={})
        assert analysis.status_code == 200, analysis.text
        value['analysis'] = analysis.json()
    return value


def draft_input(case_value=None, **changes):
    value = {'patient_name': '', 'age_text': '', 'sex': '未知', 'symptoms': '', 'history': '',
        'examination': '', 'image_ids': [], 'supplement': '', 'disease': '', 'step': 0, 'case_id': None}
    if case_value:
        for field in ['patient_name', 'sex', 'symptoms', 'history', 'examination', 'image_ids']:
            value[field] = case_value[field]
        value.update(age_text=str(case_value['age']), case_id=case_value['id'])
    return {**value, **changes}


def test_incomplete_draft_crud_and_version_conflict(client):
    headers = auth(client)
    first = client.post('/api/drafts', headers=headers, json={'patient_name': '尚未完成', 'age_text': '待确认'})
    assert first.status_code == 201, first.text
    draft = first.json()
    path = f'/api/drafts/{draft["id"]}'
    assert draft['version'] == 1 and draft['images'] == [] and draft['linked_case'] is None
    assert draft['created_at'] == draft['updated_at']
    assert client.get(path, headers=headers).json() == draft
    assert client.get('/api/drafts', headers=headers).json() == [draft]
    payload = draft_input(patient_name='修改后', age_text='26', supplement='等待检查')
    updated = client.patch(path, headers=headers, json={**payload, 'version': 1})
    assert updated.status_code == 200, updated.text
    assert updated.json()['version'] == 2 and updated.json()['patient_name'] == '修改后'
    stale = client.patch(path, headers=headers, json={**payload, 'patient_name': '过期内容', 'version': 1})
    assert stale.status_code == 409
    assert client.get(path, headers=headers).json() == updated.json()
    assert client.delete(path, headers=headers).status_code == 200
    assert client.get(path, headers=headers).status_code == 404
    assert client.get('/api/drafts', headers=headers).json() == []


def test_draft_survives_app_restart(tmp_path):
    settings = Settings(database_path=str(tmp_path / 'persistent.sqlite3'), upload_dir=str(tmp_path / 'uploads'))
    with TestClient(create_app(settings)) as first:
        headers = auth(first)
        draft = first.post('/api/drafts', headers=headers, json=draft_input(supplement='未完成问诊')).json()
    with TestClient(create_app(settings)) as second:
        assert second.get(f'/api/drafts/{draft["id"]}', headers=headers).json() == draft


def test_record_routes_require_auth_and_hide_other_accounts(client):
    headers = auth(client)
    image = upload(client, headers)
    saved_case = case(client, headers, [image['id']])
    draft = client.post('/api/drafts', headers=headers, json=draft_input(saved_case)).json()
    other = other_auth(client)
    paths = [f'/api/drafts/{draft["id"]}', f'/api/cases/{saved_case["id"]}',
        f'/api/uploads/{image["id"]}/content']
    for path in paths:
        assert client.get(path).status_code == 401
        assert client.get(path, headers=other).status_code == 404
    assert client.get('/api/drafts').status_code == 401
    assert client.get('/api/drafts', headers=other).json() == []
    for request_headers, expected in [({}, 401), (other, 404)]:
        path = f'/api/drafts/{draft["id"]}'
        assert client.patch(path, headers=request_headers, json={'version': 1}).status_code == expected
        assert client.delete(path, headers=request_headers).status_code == expected
    assert client.post('/api/drafts', json={}).status_code == 401
    assert client.post('/api/records/review', json={}).status_code == 401
    # Referencing another account's object must fail even if the submitted patient fields differ.
    other_draft = client.post('/api/drafts', headers=other, json={}).json()
    for payload in [{'image_ids': [image['id']]}, {'case_id': saved_case['id']}]:
        assert client.post('/api/drafts', headers=other, json=payload).status_code == 404
        assert client.post('/api/records/review', headers=other, json=payload).status_code == 404
        assert client.patch(f'/api/drafts/{other_draft["id"]}', headers=other,
            json={**payload, 'version': 1}).status_code == 404
    assert client.get(f'/api/drafts/{draft["id"]}', headers=headers).json() == draft


@pytest.mark.parametrize('payload', [
    {'patient_name': '名' * 51}, {'age_text': '1' * 21}, {'symptoms': '文' * 5001},
    {'supplement': '文' * 5001}, {'disease': '病' * 201}, {'image_ids': ['id'] * 9},
    {'step': 4}, {'step': True}, {'analysis': {'mode': 'live'}}, {'reports': []},
])
def test_draft_rejects_invalid_content_and_injected_results(client, payload):
    headers = auth(client)
    assert client.post('/api/drafts', headers=headers, json=payload).status_code == 422
    assert client.post('/api/records/review', headers=headers, json=payload).status_code == 422


def test_duplicate_images_and_missing_update_version_are_rejected(client):
    headers = auth(client)
    image_id = upload(client, headers)['id']
    duplicate = {'image_ids': [image_id, image_id]}
    assert client.post('/api/drafts', headers=headers, json=duplicate).status_code == 422
    assert client.post('/api/records/review', headers=headers, json=duplicate).status_code == 422
    draft = client.post('/api/drafts', headers=headers, json={}).json()
    assert client.patch(f'/api/drafts/{draft["id"]}', headers=headers, json={}).status_code == 422


def test_matching_case_keeps_saved_analysis_and_public_image_metadata(client):
    headers = auth(client)
    image = upload(client, headers)
    saved_case = case(client, headers, [image['id']], analyze=True)
    result = client.post('/api/drafts', headers=headers,
        json=draft_input(saved_case, step=3, supplement='两天', age_text=' 025 '))
    assert result.status_code == 201, result.text
    draft = result.json()
    assert draft['case_id'] == saved_case['id'] and draft['step'] == 3
    assert draft['linked_case'] == saved_case
    assert draft['images'] == [image] and 'path' not in draft['images'][0]
    # Supplement changes do not invalidate the analysis of unchanged patient and image fields.
    changed = client.patch(f'/api/drafts/{draft["id"]}', headers=headers,
        json={**draft_input(saved_case, step=3, supplement='三天'), 'version': 1}).json()
    assert changed['case_id'] == saved_case['id'] and changed['step'] == 3


@pytest.mark.parametrize('changes', [
    {'patient_name': '另一患者'}, {'age_text': '26'}, {'age_text': ''}, {'sex': '男'},
    {'symptoms': '新的主诉'}, {'history': '有用药'}, {'examination': '新增检查'}, {'image_ids': []},
])
def test_changed_patient_or_images_invalidate_link_without_modifying_case(client, changes):
    headers = auth(client)
    image = upload(client, headers)
    saved_case = case(client, headers, [image['id']], analyze=True)
    draft = client.post('/api/drafts', headers=headers, json=draft_input(saved_case, step=3)).json()
    updated = client.patch(f'/api/drafts/{draft["id"]}', headers=headers,
        json={**draft_input(saved_case, step=3, **changes), 'version': 1})
    assert updated.status_code == 200, updated.text
    value = updated.json()
    assert value['case_id'] is None and value['linked_case'] is None and value['step'] == 1
    detail = client.get(f'/api/cases/{saved_case["id"]}', headers=headers).json()
    assert all(detail[key] == value for key, value in saved_case.items())


def test_unanalyzed_case_and_unlinked_drafts_cannot_restore_later_steps(client):
    headers = auth(client)
    saved_case = case(client, headers)
    linked = client.post('/api/drafts', headers=headers, json=draft_input(saved_case, step=3)).json()
    assert linked['case_id'] == saved_case['id'] and linked['step'] == 1
    fresh = client.post('/api/drafts', headers=headers, json={'step': 3}).json()
    assert fresh['case_id'] is None and fresh['step'] == 1


def test_authenticated_image_content_is_jpeg_and_missing_or_external_files_are_hidden(client, tmp_path):
    headers = auth(client)
    image = upload(client, headers)
    path = f'/api/uploads/{image["id"]}/content'
    response = client.get(path, headers=headers)
    assert response.status_code == 200
    assert response.headers['content-type'] == 'image/jpeg'
    assert response.headers['cache-control'] == 'private, no-store'
    assert response.headers['x-content-type-options'] == 'nosniff'
    with Image.open(io.BytesIO(response.content)) as decoded:
        assert decoded.format == 'JPEG' and decoded.size == (32, 24)
    row = client.app.state.db.one('SELECT * FROM uploads WHERE id=?', (image['id'],))
    Path(row['path']).unlink()
    assert client.get(path, headers=headers).status_code == 404
    outside = tmp_path / 'private.jpg'
    outside.write_bytes(b'private data')
    client.app.state.db.execute('UPDATE uploads SET path=? WHERE id=?', (str(outside), image['id']))
    outside_response = client.get(path, headers=headers)
    assert outside_response.status_code == 404 and 'private data' not in outside_response.text


def test_review_is_deterministic_and_demo_analysis_is_not_clinical_evidence(client):
    headers = auth(client)
    image = upload(client, headers)
    saved_case = case(client, headers, [image['id']], analyze=True)
    payload = draft_input(saved_case, supplement='无')
    first = client.post('/api/records/review', headers=headers, json=payload)
    assert first.status_code == 200, first.text
    review = first.json()
    assert review == client.post('/api/records/review', headers=headers, json=payload).json()
    statuses = {item['field']: item['status'] for item in review['items']}
    assert statuses['history'] == statuses['supplement'] == 'recorded'
    assert statuses['analysis'] == 'pending'
    assert review['total_count'] == 9 and review['complete_count'] == 8
    assert '不是诊断准确率' in review['notice']
    assert any(item['source'] == 'local_demo' and item['mode'] == 'demo' for item in review['evidence'])
    assert not {'risk_score', 'accuracy', 'diagnosis'} & review.keys()
    blank = client.post('/api/records/review', headers=headers, json={}).json()
    assert blank['complete_count'] == 0
    assert next(item for item in blank['items'] if item['field'] == 'history')['status'] == 'missing'


def test_case_detail_associates_reports_and_preserves_review_snapshots(client):
    headers = auth(client)
    saved_case = case(client, headers)
    another_case = case(client, headers)
    report_path = f'/api/cases/{saved_case["id"]}/report'
    initial = client.post(report_path, headers=headers, json={'disease': '待评估'}).json()
    complete = client.post(report_path, headers=headers, json={'supplement': '无', 'disease': '干眼相关资料'}).json()
    assert complete['schema_version'] == 2
    assert complete['supplement'] == '无' and complete['disease'] == '干眼相关资料'
    assert initial['id'] != complete['id']
    assert client.post(report_path, headers=headers,
        json={'supplement': '无', 'disease': '干眼相关资料'}).json() == complete
    assert client.get(f'/api/reports/{initial["id"]}', headers=headers).json() == initial
    def status(report):
        return next(item['status'] for item in report['review']['items'] if item['field'] == 'supplement')
    assert status(initial) == 'missing' and status(complete) == 'recorded'
    assert any(item['source'] == 'local_template' for item in complete['review']['evidence'])
    assert '## 资料完整性检查' in complete['markdown'] and '## 资料来源' in complete['markdown']
    assert '不是诊断准确率' in complete['markdown']
    detail = client.get(f'/api/cases/{saved_case["id"]}', headers=headers).json()
    assert detail['images'] == [] and detail['reports'] == [complete, initial]
    assert detail['analysis'] is None and detail['review']['total_count'] == 9
    assert client.get(f'/api/cases/{another_case["id"]}', headers=headers).json()['reports'] == []
    exported = client.get(f'/api/reports/{complete["id"]}/export?format=markdown', headers=headers)
    assert exported.text == complete['markdown']


def test_reports_with_legacy_fingerprint_are_not_reused(client):
    headers = auth(client)
    saved_case = case(client, headers)
    path = f'/api/cases/{saved_case["id"]}/report'
    report = client.post(path, headers=headers, json={}).json()
    settings = client.app.state.settings
    old_fingerprint = digest(json.dumps({'case': saved_case,
        'request': {'supplement': '', 'disease': '待专业医师评估'}, 'mode': 'demo',
        'model': settings.ai_model, 'provider': settings.ai_base_url}, ensure_ascii=False, sort_keys=True))
    legacy = {**report, 'input_fingerprint': old_fingerprint}
    legacy.pop('review')
    legacy.pop('schema_version')
    client.app.state.db.execute('UPDATE reports SET data=? WHERE id=?',
        (json.dumps(legacy), report['id']))
    fresh = client.post(path, headers=headers, json={}).json()
    assert fresh['id'] != report['id'] and fresh['schema_version'] == 2
    assert client.get(f'/api/reports/{report["id"]}', headers=headers).json() == legacy
