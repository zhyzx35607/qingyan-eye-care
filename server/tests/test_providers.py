"""Provider boundaries are tested with HTTP fixtures; no paid API calls are made."""
import asyncio
import base64
import io
import json

import httpx
import pytest
from PIL import Image
from fastapi.testclient import TestClient

from server import services
from server.main import create_app
from server.services import ProviderError, Settings, analyze_images, analyze_risk, answer, send_sms, validate_segmentation


def mock_http(monkeypatch, handler):
    original = httpx.AsyncClient
    monkeypatch.setattr(services.httpx, 'AsyncClient', lambda **kwargs: original(transport=httpx.MockTransport(handler), **kwargs))


def test_live_ai_sse_and_context(monkeypatch):
    def handler(request):
        body = json.loads(request.content)
        assert request.url.path == '/v1/chat/completions'
        assert request.headers['authorization'] == 'Bearer test-key'
        assert body['stream'] is True
        assert [item['role'] for item in body['messages']] == ['system', 'user', 'assistant', 'user']
        events = [{'choices': [{'delta': {'content': '收到'}, 'finish_reason': None}]},
                  {'choices': [{'delta': {'content': '补充信息'}, 'finish_reason': 'stop'}]}]
        content = ''.join('data: ' + json.dumps(event) + '\n\n' for event in events) + 'data: [DONE]\n\n'
        return httpx.Response(200, text=content)
    mock_http(monkeypatch, handler)
    settings = Settings(ai_base_url='https://provider.invalid/v1', ai_api_key='test-key', ai_model='test-model')
    result = asyncio.run(answer(settings, [{'role': 'user', 'content': '问题一'}, {'role': 'assistant', 'content': '请补充'}, {'role': 'user', 'content': '补充'}]))
    assert result == '收到补充信息'


@pytest.mark.parametrize('status,body', [(401, '{}'), (200, 'data: {"choices":[{"delta":{"content":"半句话"}}]}\n\n'), (200, 'data: broken-json\n\n')])
def test_live_ai_failure_never_becomes_demo(monkeypatch, status, body):
    mock_http(monkeypatch, lambda _request: httpx.Response(status, text=body))
    settings = Settings(ai_base_url='https://provider.invalid/v1', ai_api_key='test-key', ai_model='test-model')
    with pytest.raises(ProviderError):
        asyncio.run(answer(settings, [{'role': 'user', 'content': '测试'}]))


def test_sms_gateway_and_no_code_disclosure(monkeypatch, tmp_path):
    delivered = {}
    def handler(request):
        delivered.update(json.loads(request.content))
        assert request.headers['authorization'] == 'Bearer sms-secret'
        return httpx.Response(202, json={'accepted': True})
    mock_http(monkeypatch, handler)
    settings = Settings(mode='live', database_path=str(tmp_path / 'db.sqlite'), upload_dir=str(tmp_path / 'uploads'),
                        sms_api_url='https://sms.invalid/send', sms_api_key='sms-secret')
    with TestClient(create_app(settings)) as client:
        response = client.post('/api/auth/register', json={'username': 'smsuser', 'password': 'Password123', 'phone': '13900000001', 'name': '短信用户', 'role': 'patient'})
        assert response.status_code == 201
        result = client.post('/api/auth/sms', json={'phone': '13900000001'})
        assert result.status_code == 200 and 'demo_code' not in result.json()
        assert delivered['phone'] == '13900000001' and delivered['expires_in'] == 300
        assert client.post('/api/auth/sms/login', json={'phone': delivered['phone'], 'code': delivered['code']}).status_code == 200


def test_sms_failure_invalidates_code(monkeypatch, tmp_path):
    mock_http(monkeypatch, lambda _request: httpx.Response(500, json={}))
    settings = Settings(database_path=str(tmp_path / 'db.sqlite'), upload_dir=str(tmp_path / 'uploads'), sms_api_url='https://sms.invalid/send')
    with TestClient(create_app(settings)) as client:
        result = client.post('/api/auth/sms', json={'phone': '13800000000'})
        assert result.status_code == 502
        assert client.app.state.db.one('SELECT * FROM sms_codes') is None


def test_image_service_contract_and_failure(monkeypatch, tmp_path):
    path = tmp_path / 'image.jpg'
    path.write_bytes(b'encoded-image-fixture')
    uploads = [{'path': str(path), 'mime': 'image/jpeg', 'modality': 'fundus'}]
    expected = {'quality': '清晰', 'classification': [{'label': '外部服务标签', 'score': 0.3}],
                'segmentation': {'status': 'completed', 'description': '模型分割结果'}, 'summary': '外部服务摘要'}
    def handler(request):
        body = json.loads(request.content)
        assert body['images'][0]['modality'] == 'fundus'
        assert body['images'][0]['base64']
        return httpx.Response(200, json=expected)
    mock_http(monkeypatch, handler)
    settings = Settings(image_api_url='https://image.invalid/analyze')
    result = asyncio.run(analyze_images(settings, {'age': 25}, uploads))
    assert result == {**expected, 'mode': 'live'}


def test_unconfigured_live_ai_raises():
    with pytest.raises(ProviderError):
        asyncio.run(answer(Settings(mode='live'), [{'role': 'user', 'content': '你好'}]))


def test_risk_http_contract_and_saved_history(monkeypatch, tmp_path):
    calls = []
    def handler(request):
        calls.append(json.loads(request.content))
        return httpx.Response(200, json={'summary': '外部模型风险摘要', 'items': [{'name': '风险项目', 'level': '模型分层', 'description': '外部模型说明'}]})
    mock_http(monkeypatch, handler)
    settings = Settings(database_path=str(tmp_path / 'db.sqlite'), upload_dir=str(tmp_path / 'uploads'), risk_api_url='https://risk.invalid/analyze')
    with TestClient(create_app(settings)) as client:
        token = client.post('/api/auth/login', json={'username': 'student', 'password': 'Demo@2026'}).json()['token']
        auth = {'Authorization': f'Bearer {token}'}
        assert client.post('/api/risk', headers=auth, json={}).status_code == 422
        report = client.get('/api/reports', headers=auth).json()[0]
        response = client.post('/api/risk', headers=auth, json={'report_id': report['id']})
        assert response.status_code == 201
        assert response.json()['mode'] == 'live'
        assert calls[0]['image_analysis'] is None
        assert calls[0]['patient']['age'] == 25
        assert client.get('/api/risk', headers=auth).json()[0]['id'] == response.json()['id']


def test_risk_reuses_real_image_result_without_network():
    result = {'summary': '真实模型附带风险', 'items': [{'name': '风险项目', 'level': '待复核', 'description': '模型解释'}]}
    case = {'analysis': {'mode': 'live', 'risk': result}}
    returned = asyncio.run(analyze_risk(Settings(mode='live'), case, {}, []))
    assert returned == {**result, 'mode': 'live'}


def test_bad_risk_response_is_not_demo(monkeypatch):
    mock_http(monkeypatch, lambda _request: httpx.Response(200, json={'summary': '缺少项目', 'items': [{'name': '不完整'}]}))
    with pytest.raises(ProviderError):
        asyncio.run(analyze_risk(Settings(risk_api_url='https://risk.invalid/analyze'), {'analysis': None}, {}, []))


def test_segmentation_png_mask_and_invalid_inputs():
    image = io.BytesIO()
    Image.new('RGB', (16, 16), 'white').save(image, 'PNG')
    mask = base64.b64encode(image.getvalue()).decode()
    result = validate_segmentation({'status': 'completed', 'description': 'mask', 'mask_base64': mask, 'unsafe_url': 'https://external.invalid'})
    assert result['mask_base64'] == mask
    assert 'unsafe_url' not in result
    for invalid in ['not base64!', 'data:image/png;base64,' + mask, base64.b64encode(b'fake PNG').decode(), 'a' * (7 * 1024 * 1024 + 1)]:
        with pytest.raises(ProviderError):
            validate_segmentation({'status': 'completed', 'description': 'mask', 'mask_base64': invalid})


@pytest.mark.parametrize('payload', [[], None, {'text': []}, {'text': ''}])
def test_transcription_bad_provider_shape_returns_502(monkeypatch, tmp_path, payload):
    mock_http(monkeypatch, lambda _request: httpx.Response(200, json=payload))
    settings = Settings(database_path=str(tmp_path / 'db.sqlite'), upload_dir=str(tmp_path / 'uploads'),
                        speech_api_url='https://speech.invalid/transcribe', ai_api_key='test-key')
    with TestClient(create_app(settings)) as client:
        token = client.post('/api/auth/login', json={'username': 'student', 'password': 'Demo@2026'}).json()['token']
        response = client.post('/api/speech/transcribe', headers={'Authorization': f'Bearer {token}'}, files={'file': ('a.wav', b'test-audio', 'audio/wav')})
        assert response.status_code == 502


@pytest.mark.parametrize('body', ['data: []\n\n', 'data: null\n\n', 'data: {"choices":{}}\n\n', 'data: {"choices":[{"delta":null}]}\n\n'])
def test_ai_wrong_event_shapes_raise_provider_error(monkeypatch, body):
    mock_http(monkeypatch, lambda _request: httpx.Response(200, text=body))
    with pytest.raises(ProviderError):
        asyncio.run(answer(Settings(ai_base_url='https://ai.invalid/v1', ai_api_key='key', ai_model='model'), [{'role': 'user', 'content': '测试'}]))
