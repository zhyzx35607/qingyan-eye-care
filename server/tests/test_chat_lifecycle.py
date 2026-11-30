import asyncio
import threading
import time

import pytest
from fastapi.testclient import TestClient

from server import main
from server.database import digest
from server.main import create_app
from server.tests.test_api import headers, login
from server.services import Settings


@pytest.fixture
def client(tmp_path):
    settings = Settings(database_path=str(tmp_path / 'chat.sqlite3'), upload_dir=str(tmp_path / 'uploads'))
    with TestClient(create_app(settings)) as value:
        yield value


@pytest.mark.parametrize('mutation', ['delete', 'expire', 'logout'])
def test_chat_checks_session_and_conversation_during_stream(client, monkeypatch, mutation):
    token = login(client)
    auth = headers(token)
    conversation = client.post('/api/conversations', headers=auth, json={}).json()
    second_chunk = threading.Event()

    async def controlled_stream(*args, **kwargs):
        yield '第一段'
        while not second_chunk.is_set():
            await asyncio.sleep(0.005)
        yield '不应发送的第二段'

    monkeypatch.setattr(main, 'answer_stream', controlled_stream)
    with client.websocket_connect(f'/api/ws/chat?token={token}&conversation_id={conversation["id"]}') as ws:
        ws.send_json({'text': '症状咨询'})
        assert ws.receive_json() == {'type': 'delta', 'text': '第一段'}
        if mutation == 'delete':
            client.delete(f'/api/conversations/{conversation["id"]}', headers=auth)
        elif mutation == 'expire':
            client.app.state.db.execute('UPDATE sessions SET expires_at=? WHERE token_hash=?', (time.time() - 1, digest(token)))
        else:
            client.post('/api/auth/logout', headers=auth)
        second_chunk.set()
        assert ws.receive_json()['type'] == 'error'
    assert client.app.state.db.all('SELECT * FROM messages WHERE conversation_id=?', (conversation['id'],)) == []


def test_disconnect_cancels_generation_without_duplicate_history(client, monkeypatch):
    token = login(client)
    auth = headers(token)
    conversation = client.post('/api/conversations', headers=auth, json={}).json()
    cancelled = threading.Event()

    async def endless_stream(*args, **kwargs):
        try:
            yield '初始片段'
            await asyncio.Event().wait()
        finally:
            cancelled.set()

    monkeypatch.setattr(main, 'answer_stream', endless_stream)
    with client.websocket_connect(f'/api/ws/chat?token={token}&conversation_id={conversation["id"]}') as ws:
        ws.send_json({'text': '需要重试的消息'})
        assert ws.receive_json()['type'] == 'delta'
    assert cancelled.wait(2), 'Upstream generation should be cancelled after disconnect'
    assert client.get(f'/api/conversations/{conversation["id"]}', headers=auth).json()['messages'] == []

    async def completed_stream(*args, **kwargs):
        yield '完整回答'

    monkeypatch.setattr(main, 'answer_stream', completed_stream)
    with client.websocket_connect(f'/api/ws/chat?token={token}&conversation_id={conversation["id"]}') as ws:
        ws.send_json({'text': '需要重试的消息'})
        assert ws.receive_json()['type'] == 'delta'
        assert ws.receive_json()['type'] == 'done'
    messages = client.get(f'/api/conversations/{conversation["id"]}', headers=auth).json()['messages']
    assert len(messages) == 2
    assert sum(item['role'] == 'user' for item in messages) == 1


def test_invalid_json_frame_can_recover(client):
    token = login(client)
    auth = headers(token)
    conversation = client.post('/api/conversations', headers=auth, json={}).json()
    with client.websocket_connect(f'/api/ws/chat?token={token}&conversation_id={conversation["id"]}') as ws:
        ws.send_text('not-json')
        assert ws.receive_json()['type'] == 'error'
        ws.send_json({'text': '正常问题'})
        while True:
            response = ws.receive_json()
            assert response['type'] != 'error'
            if response['type'] == 'done':
                break
