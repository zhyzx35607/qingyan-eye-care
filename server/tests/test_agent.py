"""Agent workflow tests use temporary databases and synthetic provider responses."""
import asyncio
from copy import deepcopy
import io
import json
from concurrent.futures import ThreadPoolExecutor
import threading

import httpx
import pytest
from fastapi.testclient import TestClient
from PIL import Image

from server import agent, agent_provider
from server.agent import MAX_ADVANCES, MAX_RETRIES
from server.main import create_app
from server.services import Settings, ProviderError


@pytest.fixture
def client(tmp_path):
    settings = Settings(database_path=str(tmp_path / 'agent.sqlite3'), upload_dir=str(tmp_path / 'uploads'))
    with TestClient(create_app(settings)) as value:
        yield value


def auth(client, another=False):
    if another:
        response = client.post('/api/auth/register', json={'username': 'another', 'password': 'Strong@123',
            'name': '另一账户', 'phone': '13900000000', 'role': 'patient'})
    else:
        response = client.post('/api/auth/login', json={'username': 'student', 'password': 'Demo@2026'})
    assert response.status_code in (200, 201)
    return {'Authorization': 'Bearer ' + response.json()['token']}


def record(**changes):
    return {'patient_name': '合成演示', 'age_text': '25', 'sex': '未知', 'symptoms': '双眼干涩两天',
            'history': '', 'examination': '', 'supplement': '', 'disease': '', 'image_ids': [],
            'step': 0, 'case_id': None, **changes}


def create(client, headers, value=None, goal='整理本次问诊资料'):
    result = client.post('/api/agent/runs', headers=headers, json={'goal': goal, 'record': value or record()})
    assert result.status_code == 201, result.text
    return result.json()


def advance(client, headers, run):
    result = client.post(f'/api/agent/runs/{run["id"]}/advance', headers=headers, json={'version': run['version']})
    assert result.status_code == 200, result.text
    return result.json()


def to_review(client, headers, run):
    for _ in range(8):
        if run['status'] != 'ready':
            return run
        run = advance(client, headers, run)
    pytest.fail('bounded workflow did not stop')


def upload(client, headers):
    content = io.BytesIO()
    Image.new('RGB', (64, 64), 'white').save(content, 'PNG')
    response = client.post('/api/uploads', headers=headers, data={'modality': 'fundus'},
        files={'file': ('synthetic.png', content.getvalue(), 'image/png')})
    assert response.status_code == 201
    return response.json()['id']


def model(client, headers, name='test-model'):
    owner = client.app.state.db.one('SELECT id FROM users WHERE username=?', ('student',))['id']
    value = {'source': 'custom', 'base_url': 'https://provider.invalid/v1', 'model': name, 'api_key': 'fixture-secret'}
    client.app.state.db.execute('INSERT INTO model_configs(owner_id,data) VALUES (?,?) ON CONFLICT(owner_id) DO UPDATE SET data=excluded.data',
                               (owner, json.dumps(value)))


def mock_provider(monkeypatch, handler):
    original = httpx.AsyncClient
    monkeypatch.setattr(agent_provider.httpx, 'AsyncClient', lambda **kwargs: original(transport=httpx.MockTransport(handler), **kwargs))


def tool_response(name, args=None):
    return httpx.Response(200, json={'choices': [{'finish_reason': 'tool_calls', 'message': {'role': 'assistant', 'tool_calls': [
        {'id': 'fixture-call', 'type': 'function', 'function': {'name': name, 'arguments': json.dumps(args or {})}}]}}]})


def test_demo_missing_input_edit_confirm_and_export(client):
    headers = auth(client)
    run = create(client, headers, record(patient_name='', age_text='', symptoms=''))
    run = advance(client, headers, run)
    assert run['status'] == 'waiting_input'
    assert {q['field'] for q in run['questions']} == {'patient_name', 'age_text', 'symptoms'}
    response = client.post(f'/api/agent/runs/{run["id"]}/input', headers=headers, json={'version': run['version'], 'record': record()})
    assert response.status_code == 200
    run = to_review(client, headers, response.json())
    assert run['status'] == 'waiting_review'
    assert run['planner_mode'] == 'demo' and run['mode'] == 'demo'
    assert next(s for s in run['plan'] if s['tool'] == 'analyze_images')['status'] == 'skipped'
    assert not run['report_id']
    old_hash = run['draft_hash']
    sections = deepcopy(run['artifact']['sections'])
    assert set(sections.keys()) == set(agent_provider.SECTION_NAMES)
    sections['past_history'] = '人工确认：既往资料尚未提供。'
    result = client.patch(f'/api/agent/runs/{run["id"]}/draft', headers=headers, json={'version': run['version'], 'sections': sections})
    assert result.status_code == 200
    run = result.json()
    assert run['draft_hash'] != old_hash
    assert client.post(f'/api/agent/runs/{run["id"]}/confirm', headers=headers,
        json={'version': run['version'], 'draft_hash': old_hash}).status_code == 409
    payload = {'version': run['version'], 'draft_hash': run['draft_hash']}
    result = client.post(f'/api/agent/runs/{run["id"]}/confirm', headers=headers, json=payload)
    assert result.status_code == 200
    done = result.json()
    assert done['status'] == 'completed'
    again = client.post(f'/api/agent/runs/{run["id"]}/confirm', headers=headers, json=payload)
    assert again.status_code == 200 and again.json()['report_id'] == done['report_id']
    report = client.get('/api/reports/' + done['report_id'], headers=headers).json()
    assert report['schema_version'] == 3 and report['sections']['past_history'] == sections['past_history']
    assert report['agent_run_id'] == run['id']
    for fmt in ('html', 'markdown'):
        response = client.get(f'/api/reports/{done["report_id"]}/export?format={fmt}', headers=headers)
        assert response.status_code == 200 and '人工确认' in response.text
    assert len(client.app.state.db.all('SELECT id FROM reports WHERE id=?', (done['report_id'],))) == 1
    events = done['events']
    assert [e['seq'] for e in events] == list(range(1, len(events) + 1))
    recent = client.get(f'/api/agent/runs/{run["id"]}/events?after={events[-2]["seq"]}', headers=headers).json()
    assert recent == events[-1:]


def test_images_are_called_once_and_result_has_demo_provenance(client):
    headers = auth(client)
    run = to_review(client, headers, create(client, headers, record(image_ids=[upload(client, headers)])))
    assert run['status'] == 'waiting_review'
    assert [e['tool'] for e in run['events'] if e['type'] == 'tool_completed'].count('analyze_images') == 1
    assert any(s['kind'] == 'local_demo' for s in run['artifact']['sources'])
    assert any('演示' in w for w in run['artifact']['quality']['warnings'])


def test_auth_owner_validation_versions_and_injected_fields(client):
    headers, other = auth(client), auth(client, True)
    run = create(client, headers)
    for route in ('', '/events'):
        assert client.get('/api/agent/runs/' + run['id'] + route, headers=other).status_code == 404
    for method in ('advance', 'cancel', 'retry'):
        assert client.post(f'/api/agent/runs/{run["id"]}/{method}', headers=other, json={'version': run['version']}).status_code == 404
    assert client.get('/api/agent/runs').status_code == 401
    assert client.get('/api/agent/runs', headers=other).json() == []
    image_id = upload(client, headers)
    assert client.post('/api/agent/runs', headers=other, json={'goal': '整理资料', 'record': record(image_ids=[image_id])}).status_code == 404
    assert client.post('/api/agent/runs', headers=headers, json={'goal': '整理资料', 'record': record(analysis={'mode': 'live'})}).status_code == 422
    assert client.post(f'/api/agent/runs/{run["id"]}/advance', headers=headers, json={'version': True}).status_code == 422
    original = deepcopy(run)
    run = advance(client, headers, run)
    assert client.post(f'/api/agent/runs/{run["id"]}/advance', headers=headers, json={'version': original['version']}).status_code == 409
    assert client.post(f'/api/agent/runs/{run["id"]}/confirm', headers=headers, json={'version': run['version'], 'draft_hash': 'a' * 64}).status_code == 409


def test_input_change_invalidates_old_linked_analysis(client):
    headers = auth(client)
    image_id = upload(client, headers)
    case = client.post('/api/cases', headers=headers, json={'patient_name': '旧患者', 'age': 25, 'sex': '未知', 'symptoms': '原有症状', 'image_ids': [image_id]}).json()
    assert client.post(f'/api/cases/{case["id"]}/analyze', headers=headers).status_code == 200
    run = create(client, headers, record(patient_name='', age_text='', case_id=case['id'], image_ids=[image_id]))
    assert run['record']['case_id'] is None
    assert next(s for s in run['plan'] if s['tool'] == 'analyze_images')['status'] == 'pending'
    run = advance(client, headers, run)
    run = client.post(f'/api/agent/runs/{run["id"]}/input', headers=headers,
        json={'version': run['version'], 'record': record(case_id=case['id'], image_ids=[image_id], symptoms='完全不同症状')}).json()
    assert run['record']['case_id'] is None and run['artifact'] is None
    assert all(s['status'] == 'pending' for s in run['plan'])


def test_search_no_match_and_matching_sources(client):
    store = client.app.state.agent
    assert store.search('zzzzzzxyxyz') == []
    sources = store.search('干眼 检查 资料')
    assert sources and all(s['id'] and s['title'] and s['detail'] for s in sources)
    assert any(s.get('url', '').startswith('https://www.nei.nih.gov/') for s in sources)


def test_restart_recovers_inflight_and_preserves_history(client):
    headers = auth(client)
    run = create(client, headers)
    owner = client.app.state.db.one('SELECT owner_id FROM agent_runs WHERE id=?', (run['id'],))['owner_id']
    internal = client.app.state.agent.get(run['id'], owner)
    internal['status'] = 'running'
    internal['plan'][0]['status'] = 'running'
    client.app.state.agent._save(internal, internal['version'])
    with TestClient(create_app(client.app.state.settings)) as restarted:
        restored = restarted.get('/api/agent/runs/' + run['id'], headers=headers).json()
        assert restored['status'] == 'failed' and '重启' in restored['error']
        assert restored['events'][0]['type'] == 'run_created'
        retry = restarted.post(f'/api/agent/runs/{run["id"]}/retry', headers=headers, json={'version': restored['version']}).json()
        assert to_review(restarted, headers, retry)['status'] == 'waiting_review'


def test_cancel_discards_late_result_and_parallel_advance(client, monkeypatch):
    headers = auth(client)
    run = advance(client, headers, create(client, headers))
    store = client.app.state.agent
    original = store.execute
    started, release = threading.Event(), threading.Event()
    async def pause(tool, args, data, active):
        started.set()
        await asyncio.to_thread(release.wait, 10)
        return await original(tool, args, data, active)
    monkeypatch.setattr(store, 'execute', pause)
    with ThreadPoolExecutor(max_workers=1) as executor:
        future = executor.submit(advance, client, headers, run)
        assert started.wait(5)
        current = client.get('/api/agent/runs/' + run['id'], headers=headers).json()
        assert current['status'] == 'running'
        assert client.post(f'/api/agent/runs/{run["id"]}/advance', headers=headers, json={'version': current['version']}).status_code == 409
        result = client.post(f'/api/agent/runs/{run["id"]}/cancel', headers=headers, json={'version': current['version']})
        assert result.status_code == 200
        cancelled = result.json()
        release.set()
        late = future.result(10)
    assert late == cancelled
    assert not any(e['type'] == 'tool_completed' and e['tool'] == 'search_reference' for e in late['events'])
    assert client.get('/api/agent/runs/' + run['id'], headers=headers).json() == cancelled


def test_model_tools_and_structured_compose_protocol(client, monkeypatch):
    headers = auth(client)
    model(client, headers)
    calls = []
    def handler(request):
        data = json.loads(request.content)
        assert request.headers['authorization'] == 'Bearer fixture-secret'
        assert data['stream'] is False
        if 'tools' in data:
            assert data['tool_choice'] == 'required' and data['parallel_tool_calls'] is False
            name = data['tools'][0]['function']['name']
            calls.append(name)
            return tool_response(name, {'query': '干眼 资料'} if name == 'search_reference' else {})
        sections = {name: '模型整理的已记录资料，待人工核对。' for name in agent_provider.SECTION_NAMES}
        return httpx.Response(200, json={'choices': [{'finish_reason': 'stop', 'message': {'content': json.dumps(sections)}}]})
    mock_provider(monkeypatch, handler)
    run = to_review(client, headers, create(client, headers))
    assert run['status'] == 'waiting_review' and run['planner_mode'] == 'model' and run['mode'] == 'live'
    assert calls == ['check_record', 'extract_phenotypes', 'search_reference', 'compose_record', 'quality_check']
    assert 'fixture-secret' not in json.dumps(run)
    assert any(s['kind'] == 'text_model' for s in run['artifact']['sources'])


@pytest.mark.parametrize('kind', ['unknown', 'premature', 'arguments', 'multiple', 'bad_json', 'bad_shape', 'error'])
def test_model_invalid_tools_fail_without_demo(client, monkeypatch, kind):
    headers = auth(client)
    model(client, headers)
    def handler(_request):
        if kind == 'error':
            return httpx.Response(401, text='sensitive upstream error')
        if kind == 'bad_json':
            return httpx.Response(200, text='not json')
        if kind == 'bad_shape':
            return httpx.Response(200, json={'choices': [None]})
        response = tool_response('arbitrary_code' if kind == 'unknown' else 'compose_record' if kind == 'premature' else 'check_record', {'url': 'https://invalid/'} if kind == 'arguments' else {})
        value = json.loads(response.content)
        if kind == 'multiple':
            value['choices'][0]['message']['tool_calls'] *= 2
        return httpx.Response(200, json=value)
    mock_provider(monkeypatch, handler)
    run = advance(client, headers, create(client, headers))
    assert run['status'] == 'failed' and run['planner_mode'] == 'model'
    assert not run['artifact'] and run['error']
    assert not any(e['type'] == 'tool_completed' for e in run['events'])
    assert 'sensitive upstream error' not in json.dumps(run)


def test_duplicate_tool_and_retry_limit(client, monkeypatch):
    headers = auth(client)
    model(client, headers)
    mock_provider(monkeypatch, lambda request: tool_response('check_record'))
    run = advance(client, headers, create(client, headers))
    assert run['status'] == 'ready'
    run = advance(client, headers, run)
    assert run['status'] == 'failed'
    for _ in range(MAX_RETRIES):
        run = client.post(f'/api/agent/runs/{run["id"]}/retry', headers=headers, json={'version': run['version']}).json()
        assert run['status'] == 'ready'
        run = advance(client, headers, run)
    assert client.post(f'/api/agent/runs/{run["id"]}/retry', headers=headers, json={'version': run['version']}).status_code == 409


@pytest.mark.parametrize('content', ['```json\n{}\n```', '{"assessment":"只返回一段"}', 'null'])
def test_bad_composition_cannot_become_demo_or_review(client, monkeypatch, content):
    headers = auth(client)
    model(client, headers)
    def handler(request):
        payload = json.loads(request.content)
        if 'tools' in payload:
            name = payload['tools'][0]['function']['name']
            return tool_response(name, {'query': '资料'} if name == 'search_reference' else {})
        return httpx.Response(200, json={'choices': [{'finish_reason': 'stop', 'message': {'content': content}}]})
    mock_provider(monkeypatch, handler)
    run = to_review(client, headers, create(client, headers))
    assert run['status'] == 'failed' and run['planner_mode'] == 'model'
    assert not run['artifact'] and not run['report_id']
    assert next(s for s in run['plan'] if s['tool'] == 'compose_record')['status'] == 'failed'


def test_failed_image_provider_retains_step_for_retry(client, monkeypatch):
    headers = auth(client)
    run = advance(client, headers, create(client, headers, record(image_ids=[upload(client, headers)])))
    run = advance(client, headers, run)  # extract_phenotypes
    async def fail(*args):
        raise ProviderError('图像服务调用失败')
    monkeypatch.setattr(agent, 'analyze_images', fail)
    failed = advance(client, headers, run)
    assert failed['status'] == 'failed'
    assert failed['artifact'] is None
    assert next(s for s in failed['plan'] if s['tool'] == 'analyze_images')['status'] == 'failed'
    assert not any(e['tool'] == 'analyze_images' and e['type'] == 'tool_completed' for e in failed['events'])


def test_matching_case_reuses_verified_analysis_without_second_call(client, monkeypatch):
    headers = auth(client)
    image_id = upload(client, headers)
    value = record(image_ids=[image_id])
    case_data = {k: value[k] for k in ('patient_name', 'sex', 'symptoms', 'history', 'examination', 'image_ids')}
    case_data['age'] = 25
    case = client.post('/api/cases', headers=headers, json=case_data).json()
    assert client.post(f'/api/cases/{case["id"]}/analyze', headers=headers).status_code == 200
    async def forbidden(*args):
        pytest.fail('valid linked analysis should be reused')
    monkeypatch.setattr(agent, 'analyze_images', forbidden)
    run = create(client, headers, record(image_ids=[image_id], case_id=case['id']))
    assert run['record']['case_id'] == case['id']
    result = to_review(client, headers, run)
    assert result['status'] == 'waiting_review'
    assert next(s for s in result['plan'] if s['tool'] == 'analyze_images')['status'] == 'skipped'


def test_config_change_during_tool_discards_result(client, monkeypatch):
    headers = auth(client)
    store = client.app.state.agent
    original = store.execute
    async def change(tool, args, data, active):
        result = await original(tool, args, data, active)
        owner = data['_owner_id']
        value = {'source': 'custom', 'base_url': 'https://changed.invalid/v1', 'model': 'changed', 'api_key': ''}
        store.db.execute('INSERT INTO model_configs(owner_id,data) VALUES (?,?)', (owner, json.dumps(value)))
        return result
    monkeypatch.setattr(store, 'execute', change)
    run = advance(client, headers, create(client, headers))
    assert run['status'] == 'failed' and '执行期间' in run['error']
    assert not any(e['type'] == 'tool_completed' for e in run['events'])
    assert next(s for s in run['plan'] if s['tool'] == 'check_record')['status'] == 'failed'


def test_config_change_and_max_steps_are_explicit(client):
    headers = auth(client)
    run = create(client, headers)
    model(client, headers)
    failed = advance(client, headers, run)
    assert failed['status'] == 'failed' and '配置已改变' in failed['error']
    assert failed['planner_mode'] == 'demo'
    owner = client.app.state.db.one('SELECT owner_id FROM agent_runs WHERE id=?', (run['id'],))['owner_id']
    internal = client.app.state.agent.get(run['id'], owner)
    internal['_advances'], internal['status'] = MAX_ADVANCES, 'ready'
    client.app.state.agent._save(internal, internal['version'])
    assert client.post(f'/api/agent/runs/{run["id"]}/advance', headers=headers, json={'version': internal['version']}).status_code == 409


@pytest.mark.parametrize('value', [{}, {name: '' for name in agent_provider.SECTION_NAMES}, {name: 'x' * 5001 for name in agent_provider.SECTION_NAMES}])
def test_invalid_structured_sections_are_rejected(value):
    with pytest.raises(ProviderError):
        agent_provider.validate_sections(value)


def test_edit_rejects_unknown_sections(client):
    headers = auth(client)
    run = to_review(client, headers, create(client, headers))
    response = client.patch(f'/api/agent/runs/{run["id"]}/draft', headers=headers,
        json={'version': run['version'], 'sections': {'diagnosis': '不允许'}})
    assert response.status_code == 422
    assert client.get('/api/agent/runs/' + run['id'], headers=headers).json()['draft_hash'] == run['draft_hash']


def test_concurrent_confirm_is_atomic_and_idempotent(client):
    headers = auth(client)
    run = to_review(client, headers, create(client, headers))
    payload = {'version': run['version'], 'draft_hash': run['draft_hash']}
    with ThreadPoolExecutor(max_workers=2) as executor:
        futures = [executor.submit(client.post, f'/api/agent/runs/{run["id"]}/confirm', headers=headers, json=payload) for _ in range(2)]
        responses = [f.result(10) for f in futures]
    assert all(r.status_code == 200 for r in responses)
    assert responses[0].json()['report_id'] == responses[1].json()['report_id']
    events = responses[1].json()['events']
    assert sum(e['type'] == 'report_confirmed' for e in events) == 1


def test_confirmation_keeps_snapshot_and_html_escapes_manual_input(client):
    headers = auth(client)
    run = to_review(client, headers, create(client, headers))
    sections = deepcopy(run['artifact']['sections'])
    sections['preliminary_diagnosis'] = '<script>alert("fixture")</script> 人工核对资料。'
    run = client.patch(f'/api/agent/runs/{run["id"]}/draft', headers=headers, json={'version': run['version'], 'sections': sections}).json()
    run = client.post(f'/api/agent/runs/{run["id"]}/confirm', headers=headers, json={'version': run['version'], 'draft_hash': run['draft_hash']}).json()
    report_id = run['report_id']
    assert client.patch(f'/api/agent/runs/{run["id"]}/draft', headers=headers, json={'version': run['version'], 'sections': sections}).status_code == 409
    result = client.get(f'/api/reports/{report_id}/export?format=html', headers=headers)
    assert '<script>' not in result.text and '&lt;script&gt;' in result.text
    with TestClient(create_app(client.app.state.settings)) as restarted:
        restored = restarted.get('/api/agent/runs/' + run['id'], headers=headers).json()
        assert restored['status'] == 'completed' and restored['report_id'] == report_id
        assert restarted.get('/api/reports/' + report_id, headers=headers).json()['sections'] == sections
