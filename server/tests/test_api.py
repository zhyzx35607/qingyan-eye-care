import io
import json
import time

import pytest
from fastapi.testclient import TestClient
from PIL import Image

from server.database import digest
from server.main import create_app
from server.services import Settings


@pytest.fixture
def client(tmp_path):
    settings = Settings(database_path=str(tmp_path / 'test.sqlite3'), upload_dir=str(tmp_path / 'uploads'))
    app = create_app(settings)
    with TestClient(app) as test_client:
        yield test_client


def login(client):
    response = client.post('/api/auth/login', json={'username': 'student', 'password': 'Demo@2026'})
    assert response.status_code == 200
    return response.json()['token']


def headers(token):
    return {'Authorization': f'Bearer {token}'}


def upload(client, auth):
    data = io.BytesIO()
    Image.new('RGB', (512, 512), (150, 35, 25)).save(data, 'PNG')
    response = client.post('/api/uploads', headers=auth, data={'modality': 'fundus'}, files={'file': ('test.png', data.getvalue(), 'image/png')})
    assert response.status_code == 201, response.text
    return response.json()['id']


def create_case(client, auth, image_ids=None, name='测试患者'):
    response = client.post('/api/cases', headers=auth, json={'patient_name': name, 'age': 25, 'sex': '女', 'symptoms': '双眼不适两天', 'history': '无', 'examination': '未检查', 'image_ids': image_ids or []})
    assert response.status_code == 201, response.text
    return response.json()


def test_full_clinical_flow_and_export(client):
    auth = headers(login(client))
    image_id = upload(client, auth)
    case = create_case(client, auth, [image_id])
    premature = client.post(f'/api/cases/{case["id"]}/report', headers=auth, json={})
    assert premature.status_code == 409
    analysis = client.post(f'/api/cases/{case["id"]}/analyze', headers=auth, json={})
    assert analysis.status_code == 200
    assert analysis.json()['mode'] == 'demo'
    assert '样例' in analysis.json()['classification'][0]['label']
    assert analysis.json()['segmentation']['status'] == 'not_performed'
    stored_cases = client.get('/api/cases', headers=auth).json()
    assert next(item for item in stored_cases if item['id'] == case['id'])['analysis'] == analysis.json()
    response = client.post(f'/api/cases/{case["id"]}/report', headers=auth, json={'supplement': '双眼，持续两天', 'disease': '待评估'})
    assert response.status_code == 201
    report = response.json()
    assert report['mode'] == 'demo'
    assert '非真实诊断' in report['markdown']
    assert client.get(f'/api/reports/{report["id"]}', headers=auth).json() == report
    markdown = client.get(f'/api/reports/{report["id"]}/export?format=markdown', headers=auth)
    assert markdown.status_code == 200 and 'attachment' in markdown.headers['content-disposition']
    assert markdown.text == report['markdown']
    html = client.get(f'/api/reports/{report["id"]}/export?format=html', headers=auth)
    assert html.status_code == 200 and '<h1>' in html.text
    assert client.post('/api/risk', headers=auth, json={'report_id': report['id']}).status_code == 201
    assert len(client.get('/api/risk', headers=auth).json()) == 1
    treatment = client.post('/api/treatments', headers=auth, json={'question': '复诊需要准备哪些资料？'})
    assert treatment.status_code == 201 and treatment.json()['mode'] == 'demo'
    assert len(client.get('/api/treatments', headers=auth).json()) == 1
    assert client.delete(f'/api/reports/{report["id"]}', headers=auth).status_code == 200
    assert client.get(f'/api/reports/{report["id"]}', headers=auth).status_code == 404


def test_account_isolation_and_password_hash(client):
    first = headers(login(client))
    image_id = upload(client, first)
    case = create_case(client, first, [image_id])
    conversation = client.post('/api/conversations', headers=first, json={}).json()
    report_id = client.get('/api/reports', headers=first).json()[0]['id']
    registered = client.post('/api/auth/register', json={'username': 'second', 'password': 'Strong@123', 'name': '另一用户', 'phone': '13900000000', 'role': 'patient'})
    assert registered.status_code == 201
    second = headers(registered.json()['token'])
    row = client.app.state.db.one('SELECT * FROM users WHERE username=?', ('second',))
    assert row['password_hash'].startswith('pbkdf2_sha256$')
    assert 'Strong@123' not in row['password_hash']
    assert client.get('/api/reports', headers=second).json() == []
    for path in [f'/reports/{report_id}', f'/reports/{report_id}/export', f'/conversations/{conversation["id"]}']:
        assert client.get('/api' + path, headers=second).status_code == 404
    assert client.delete(f'/api/reports/{report_id}', headers=second).status_code == 404
    assert client.post(f'/api/cases/{case["id"]}/analyze', headers=second, json={}).status_code == 404
    assert client.post('/api/risk', headers=second, json={'report_id': report_id}).status_code == 404
    invalid = client.post('/api/cases', headers=second, json={'patient_name': '盗用图片', 'age': 20, 'sex': '男', 'symptoms': '不适', 'image_ids': [image_id]})
    assert invalid.status_code == 404
    with client.websocket_connect(f'/api/ws/chat?token={registered.json()["token"]}&conversation_id={conversation["id"]}') as ws:
        assert ws.receive_json()['type'] == 'error'


def test_validation_bad_images_and_empty_fields(client):
    auth = headers(login(client))
    assert client.post('/api/uploads', headers=auth, data={'modality': 'fundus'}, files={'file': ('bad.png', b'not a picture', 'image/png')}).status_code == 422
    assert client.post('/api/uploads', headers=auth, data={'modality': 'fundus'}, files={'file': ('bad.svg', b'<svg/>', 'image/svg+xml')}).status_code == 415
    assert client.post('/api/uploads', headers=auth, data={'modality': 'wrong'}, files={'file': ('bad.png', b'x', 'image/png')}).status_code == 422
    assert client.post('/api/cases', headers=auth, json={'patient_name': ' ', 'age': -1, 'sex': '女', 'symptoms': ' '}).status_code == 422
    assert client.post('/api/treatments', headers=auth, json={'question': '  '}).status_code == 422
    assert client.get('/api/reports').status_code == 401
    unknown = client.post('/api/cases', headers=auth, json={'patient_name': '名' * 50, 'age': 20, 'sex': '未知', 'symptoms': '视物不适'})
    assert unknown.status_code == 201


def test_sms_wrong_expired_consumed_and_attempt_limit(client):
    phone = '13800000000'
    sent = client.post('/api/auth/sms', json={'phone': phone})
    assert sent.status_code == 200
    code = sent.json()['demo_code']
    assert len(code) == 6
    assert client.post('/api/auth/sms', json={'phone': phone}).status_code == 429
    wrong = '000000' if code != '000000' else '111111'
    assert client.post('/api/auth/sms/login', json={'phone': phone, 'code': wrong}).status_code == 400
    correct = client.post('/api/auth/sms/login', json={'phone': phone, 'code': code})
    assert correct.status_code == 200
    assert client.post('/api/auth/sms/login', json={'phone': phone, 'code': code}).status_code == 400
    sent = client.post('/api/auth/sms', json={'phone': phone})
    code = sent.json()['demo_code']
    client.app.state.db.execute('UPDATE sms_codes SET expires_at=? WHERE phone=?', (time.time() - 1, phone))
    assert client.post('/api/auth/sms/login', json={'phone': phone, 'code': code}).status_code == 400
    client.app.state.db.execute('UPDATE sms_codes SET expires_at=?,attempts=5 WHERE phone=?', (time.time() + 300, phone))
    assert client.post('/api/auth/sms/login', json={'phone': phone, 'code': code}).status_code == 400


def test_session_expiry_logout_and_profile(client):
    token = login(client)
    auth = headers(token)
    response = client.patch('/api/auth/me', headers=auth, json={'name': '修改姓名', 'role': 'patient'})
    assert response.status_code == 200 and response.json()['role'] == 'patient'
    assert client.get('/api/auth/me', headers=auth).json()['name'] == '修改姓名'
    assert client.post('/api/auth/logout', headers=auth).status_code == 200
    assert client.get('/api/auth/me', headers=auth).status_code == 401
    token = login(client)
    client.app.state.db.execute('UPDATE sessions SET expires_at=? WHERE token_hash=?', (time.time() - 1, digest(token)))
    assert client.get('/api/auth/me', headers=headers(token)).status_code == 401


def test_profile_patch_preserves_unspecified_fields(client):
    auth = headers(login(client))
    initial = client.get('/api/auth/me', headers=auth).json()
    changed = client.patch('/api/auth/me', headers=auth, json={'role': 'patient'})
    assert changed.status_code == 200
    assert changed.json()['name'] == initial['name']
    assert changed.json()['role'] == 'patient'
    changed = client.patch('/api/auth/me', headers=auth, json={'name': '新姓名'})
    assert changed.status_code == 200 and changed.json()['role'] == 'patient'
    for body in [{}, {'name': None}, {'role': None}, {'name': '  '}, {'unknown': 'field'}]:
        assert client.patch('/api/auth/me', headers=auth, json=body).status_code == 422
    saved = client.get('/api/auth/me', headers=auth).json()
    assert saved['name'] == '新姓名' and saved['role'] == 'patient'


def test_report_retry_reuses_same_result(client):
    auth = headers(login(client))
    case = create_case(client, auth)
    path = f'/api/cases/{case["id"]}/report'
    first = client.post(path, headers=auth, json={'supplement': '两天'}).json()
    retry = client.post(path, headers=auth, json={'supplement': '两天'}).json()
    assert first['id'] == retry['id']
    changed = client.post(path, headers=auth, json={'supplement': '三天'}).json()
    assert changed['id'] != first['id']


def test_websocket_stream_multiturn_history_and_delete(client):
    token = login(client)
    auth = headers(token)
    conversation = client.post('/api/conversations', headers=auth, json={}).json()
    with client.websocket_connect(f'/api/ws/chat?token={token}&conversation_id={conversation["id"]}') as ws:
        for turn, text in enumerate(['眼部不适', '两天，双眼'], 1):
            ws.send_json({'text': text, 'image_ids': []})
            chunks = []
            while True:
                event = ws.receive_json()
                assert event['type'] != 'error', event
                if event['type'] == 'done':
                    assert event['mode'] == 'demo'
                    break
                chunks.append(event['text'])
            assert len(chunks) > 1
            assert f'第 {turn} 轮' in ''.join(chunks)
        ws.send_json({'text': '', 'image_ids': []})
        assert ws.receive_json()['type'] == 'error'
    detail = client.get(f'/api/conversations/{conversation["id"]}', headers=auth).json()
    assert len(detail['messages']) == 4
    assert detail['messages'][1]['mode'] == 'demo'
    assert detail['messages'][0]['image_ids'] == []
    assert [message['role'] for message in detail['messages']] == ['user', 'assistant', 'user', 'assistant']
    assert detail['title'] == '眼部不适'
    assert client.delete(f'/api/conversations/{conversation["id"]}', headers=auth).status_code == 200
    assert client.app.state.db.one('SELECT * FROM messages WHERE conversation_id=?', (conversation['id'],)) is None


def test_provider_unconfigured_and_live_mode(tmp_path, client):
    token = login(client)
    with client.websocket_connect(f'/api/ws/voice?token={token}') as ws:
        assert ws.receive_json()['type'] == 'error'
    assert client.post('/api/speech/transcribe', headers=headers(token), files={'file': ('a.wav', b'audio', 'audio/wav')}).status_code == 503
    settings = Settings(mode='live', database_path=str(tmp_path / 'live.sqlite3'), upload_dir=str(tmp_path / 'live-uploads'))
    with TestClient(create_app(settings)) as live:
        assert live.get('/api/health').json()['mode'] == 'live'
        assert live.post('/api/auth/login', json={'username': 'student', 'password': 'Demo@2026'}).status_code == 401
        assert live.post('/api/auth/sms', json={'phone': '13800000000'}).status_code == 503


def test_html_export_escapes_patient_input(client):
    auth = headers(login(client))
    case = create_case(client, auth, name='<script>alert(1)</script>')
    report = client.post(f'/api/cases/{case["id"]}/report', headers=auth, json={}).json()
    html = client.get(f'/api/reports/{report["id"]}/export?format=html', headers=auth)
    assert '<script>' not in html.text
    assert '&lt;script&gt;' in html.text


def test_persistence_across_app_restart(tmp_path):
    settings = Settings(database_path=str(tmp_path / 'persist.sqlite3'), upload_dir=str(tmp_path / 'uploads'))
    with TestClient(create_app(settings)) as first:
        token = login(first)
        case = create_case(first, headers(token))
    with TestClient(create_app(settings)) as second:
        assert any(item['id'] == case['id'] for item in second.get('/api/cases', headers=headers(token)).json())
