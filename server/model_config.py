"""Account-owned text model configuration; credentials never appear in responses."""
from __future__ import annotations

import asyncio
import json
from dataclasses import replace
from typing import Literal
from urllib.parse import urlsplit

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field, field_validator

try:
    from .services import ProviderError, answer
except ImportError:
    from services import ProviderError, answer


class ModelConfig(BaseModel):
    model_config = ConfigDict(extra='forbid')
    source: Literal['server', 'demo', 'custom'] = 'server'
    base_url: str = Field(default='', max_length=500)
    model: str = Field(default='', max_length=200)
    api_key: str | None = Field(default=None, max_length=4096)
    clear_key: bool = False

    @field_validator('base_url')
    @classmethod
    def valid_url(cls, value):
        value = value.strip().rstrip('/')
        if not value:
            return value
        try:
            url = urlsplit(value)
            port = url.port
        except ValueError:
            raise ValueError('接口地址格式无效')
        if (url.scheme not in {'http', 'https'} or not url.hostname or url.username
                or url.password or url.query or url.fragment or any(c.isspace() for c in value)):
            raise ValueError('请输入 HTTP 或 HTTPS 接口基础地址')
        if value.endswith('/chat/completions'):
            raise ValueError('请填写基础地址，不含 /chat/completions')
        return value

    @field_validator('model')
    @classmethod
    def strip_model(cls, value):
        return value.strip()

    @field_validator('api_key')
    @classmethod
    def valid_key(cls, value):
        if value is not None and ('\n' in value or '\r' in value):
            raise ValueError('密钥不能包含换行')
        return value.strip() if value is not None else None


class ModelConfigStore:
    def __init__(self, db, defaults):
        self.db, self.defaults = db, defaults

    def read(self, owner_id):
        row = self.db.one('SELECT data FROM model_configs WHERE owner_id=?', (owner_id,))
        return json.loads(row['data']) if row else {
            'source': 'server', 'base_url': '', 'model': '', 'api_key': ''}

    def public(self, value):
        return {key: value[key] for key in ['source', 'base_url', 'model']} | {
            'has_api_key': bool(value['api_key']),
            'server_configured': self.defaults.ai_configured,
        }

    def merge(self, owner_id, body):
        old = self.read(owner_id)
        key = old['api_key'] if body.api_key is None else body.api_key
        if body.clear_key:
            key = ''
        if body.base_url != old['base_url'] and old['api_key'] and body.api_key is None and not body.clear_key:
            raise HTTPException(422, '接口地址已改变，请重新填写密钥或选择清除密钥。')
        result = {'source': body.source, 'base_url': body.base_url, 'model': body.model, 'api_key': key}
        if body.source == 'custom':
            self.require_complete(result)
        return result

    @staticmethod
    def require_complete(value):
        if not value['base_url'] or not value['model']:
            raise HTTPException(422, '启用或测试自定义模型前，请填写接口基础地址和模型名称。')

    def save(self, owner_id, body):
        value = self.merge(owner_id, body)
        self.db.execute('INSERT INTO model_configs(owner_id,data) VALUES (?,?) '
                        'ON CONFLICT(owner_id) DO UPDATE SET data=excluded.data',
                        (owner_id, json.dumps(value, ensure_ascii=False)))
        return self.public(value)

    def effective(self, owner_id):
        value = self.read(owner_id)
        if value['source'] == 'server':
            return self.defaults
        if value['source'] == 'demo':
            return replace(self.defaults, mode='demo', ai_base_url='', ai_model='', ai_api_key='')
        return replace(self.defaults, mode='live', ai_base_url=value['base_url'],
                       ai_model=value['model'], ai_api_key=value['api_key'])

    async def probe(self, owner_id, body):
        value = self.merge(owner_id, body)
        self.require_complete(value)
        candidate = replace(self.defaults, mode='live', ai_base_url=value['base_url'],
                            ai_model=value['model'], ai_api_key=value['api_key'])
        async def consume():
            # Fixed synthetic message: no patient data or conversation history is sent.
            result = await answer(candidate, [{'role': 'user', 'content': '这是接口连接测试，请仅回复：连接成功。'}])
            return {'ok': True, 'message': '已收到完整流式回复，可以启用此模型。',
                    'preview': result[:200], 'model': value['model']}
        try:
            return await asyncio.wait_for(consume(), timeout=15)
        except asyncio.TimeoutError:
            raise ProviderError('连接测试超时，请检查地址、模型与网络后重试。')
