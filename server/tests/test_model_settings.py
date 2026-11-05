import json

import httpx
import pytest
from fastapi.testclient import TestClient

from server import services
from server.main import create_app
from server.services import Settings


@pytest.fixture
def client(tmp_path):
    with TestClient(create_app(Settings(database_path=str(tmp_path / 'db.sqlite'),
                                        upload_dir=str(tmp_path / 'uploads')))) as client:
        yield client


def auth(client):
    return {'Authorization': 'Bearer ' + client.post('/api/auth/login', json={
        'username': 'student', 'password': 'Demo@2026'}).json()['token']}


def mock_model(monkeypatch, handler):
    original = httpx.AsyncClient
    monkeypatch.setattr(services.httpx, 'AsyncClient',
                        lambda **kwargs: original(transport=httpx.MockTransport(handler), **kwargs))


def complete(text='测试成功'):
    return httpx.Response(200, text='data: ' + json.dumps({'choices': [
        {'delta': {'content': text}, 'finish_reason': 'stop'}]}) + '\n\ndata: [DONE]\n\n')


def test_config_auth_private_draft_and_restart(client, monkeypatch):
    assert client.get('/api/settings/model').status_code == 401
    assert client.patch('/api/settings/model', json={}).status_code == 401
    assert client.post('/api/settings/model/test', json={}).status_code == 401
    headers = auth(client)
    mock_model(monkeypatch, lambda _: pytest.fail('Saving a draft must not contact providers'))
    draft = {'source': 'demo', 'base_url': 'http://127.0.0.1:8000/v1/',
             'model': 'my-model', 'api_key': 'private-fixture-key'}
    result = client.patch('/api/settings/model', headers=headers, json=draft)
    assert result.status_code == 200 and result.json()['has_api_key']
    assert 'private-fixture-key' not in result.text and '"api_key"' not in result.text
    assert client.get('/api/health', headers=headers).json()['ai_configured'] is False
    saved = client.get('/api/settings/model', headers=headers).json()
    assert saved['base_url'] == 'http://127.0.0.1:8000/v1'
    with TestClient(create_app(client.app.state.settings)) as restarted:
        assert restarted.get('/api/settings/model', headers=headers).json() == saved
    registered = client.post('/api/auth/register', json={
        'username': 'another', 'password': 'Password123', 'name': '另一账户',
        'phone': '13900000888', 'role': 'patient'}).json()
    other = client.get('/api/settings/model', headers={'Authorization': 'Bearer ' + registered['token']}).json()
    assert other['source'] == 'server' and not other['has_api_key'] and not other['base_url']


@pytest.mark.parametrize('base_url', ['file:///tmp', 'https://x.invalid/v1?token=key',
                                     'http://name:password@localhost/v1', 'http://localhost:bad/v1',
                                     'https://x.invalid/v1#fragment', 'https://x.invalid/v1/chat/completions'])
def test_config_rejects_invalid_urls(client, base_url):
    result = client.patch('/api/settings/model', headers=auth(client), json={'base_url': base_url})
    assert result.status_code == 422


def test_config_key_preserve_clear_and_host_change(client):
    headers = auth(client)
    value = {'source': 'custom', 'base_url': 'http://127.0.0.1:8000/v1', 'model': 'test', 'api_key': 'key'}
    assert client.patch('/api/settings/model', headers=headers, json=value).status_code == 200
    value.pop('api_key')
    value['model'] = 'other'
    assert client.patch('/api/settings/model', headers=headers, json=value).json()['has_api_key']
    value['base_url'] = 'https://another.invalid/v1'
    assert client.patch('/api/settings/model', headers=headers, json=value).status_code == 422
    value['clear_key'] = True
    assert not client.patch('/api/settings/model', headers=headers, json=value).json()['has_api_key']
    assert client.get('/api/health', headers=headers).json()['ai_configured']


def test_probe_is_synthetic_does_not_save_and_supports_no_key(client, monkeypatch):
    requests = []
    def handler(request):
        requests.append(json.loads(request.content))
        assert request.url.path == '/v1/chat/completions'
        assert 'authorization' not in request.headers
        assert requests[-1]['messages'][-1]['content'] == '这是接口连接测试，请仅回复：连接成功。'
        return complete()
    mock_model(monkeypatch, handler)
    headers = auth(client)
    before = client.get('/api/settings/model', headers=headers).json()
    value = {'source': 'demo', 'base_url': 'http://localhost:8000/v1', 'model': 'self-hosted'}
    result = client.post('/api/settings/model/test', headers=headers, json=value)
    assert result.status_code == 200 and result.json()['ok']
    assert client.get('/api/settings/model', headers=headers).json() == before
    value['source'] = 'custom'
    assert client.patch('/api/settings/model', headers=headers, json=value).status_code == 200
    assert client.get('/api/health', headers=headers).json()['ai_configured']
    assert len(requests) == 1


def test_enabled_config_used_by_chat_treatment_and_report(client, monkeypatch):
    calls = []
    def handler(request):
        body = json.loads(request.content)
        calls.append(body)
        assert body['model'] == 'my-model'
        assert request.headers['authorization'] == 'Bearer key'
        return complete('自建服务回复')
    mock_model(monkeypatch, handler)
    headers = auth(client)
    config = {'source': 'custom', 'base_url': 'https://provider.invalid/v1', 'model': 'my-model', 'api_key': 'key'}
    assert client.patch('/api/settings/model', headers=headers, json=config).status_code == 200
    assert client.get('/api/health', headers=headers).json()['mode'] == 'live'
    conv = client.post('/api/conversations', headers=headers, json={}).json()
    with client.websocket_connect('/api/ws/chat?token=' + headers['Authorization'][7:] + '&conversation_id=' + conv['id']) as ws:
        ws.send_json({'text': '连接后的问诊'})
        assert ws.receive_json() == {'type': 'delta', 'text': '自建服务回复'}
        assert ws.receive_json() == {'type': 'done', 'mode': 'live'}
    result = client.post('/api/treatments', headers=headers, json={'question': '复诊资料如何整理'})
    assert result.status_code == 201 and result.json()['answer'] == '自建服务回复'
    case = client.post('/api/cases', headers=headers, json={
        'patient_name': '虚构患者', 'age': 20, 'sex': '未知', 'symptoms': '测试症状'}).json()
    report = client.post(f'/api/cases/{case["id"]}/report', headers=headers, json={})
    assert report.status_code == 201 and report.json()['summary'] == '自建服务回复'
    assert len(calls) == 3
    config['source'] = 'demo'
    client.patch('/api/settings/model', headers=headers, json=config)
    assert client.post('/api/treatments', headers=headers, json={'question': '演示资料'}).json()['mode'] == 'demo'
    assert len(calls) == 3


def test_failed_test_not_saved_and_no_fallback(client, monkeypatch):
    mock_model(monkeypatch, lambda _: httpx.Response(401, text='private-error-content'))
    headers = auth(client)
    config = {'source': 'custom', 'base_url': 'https://provider.invalid/v1', 'model': 'test', 'api_key': 'secret'}
    failed = client.post('/api/settings/model/test', headers=headers, json=config)
    assert failed.status_code == 502 and 'private-error-content' not in failed.text and 'secret' not in failed.text
    assert client.get('/api/settings/model', headers=headers).json()['source'] == 'server'
    client.patch('/api/settings/model', headers=headers, json=config)
    assert client.post('/api/treatments', headers=headers, json={'question': '模型断连'}).status_code == 502
    assert client.get('/api/treatments', headers=headers).json() == []
    assert client.patch('/api/settings/model', headers=headers, json={'source': 'custom'}).status_code == 422
