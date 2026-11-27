"""SQLite persistence. Every clinical resource has an explicit owner_id."""
from __future__ import annotations

import hashlib
import hmac
import json
import secrets
import sqlite3
import time
import uuid
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path


def new_id() -> str:
    return uuid.uuid4().hex


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def digest(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def hash_password(password: str) -> str:
    salt = secrets.token_hex(16)
    value = hashlib.pbkdf2_hmac('sha256', password.encode(), salt.encode(), 310000)
    return f'pbkdf2_sha256$310000${salt}${value.hex()}'


def verify_password(password: str, stored: str) -> bool:
    try:
        _, rounds, salt, expected = stored.split('$')
        actual = hashlib.pbkdf2_hmac('sha256', password.encode(), salt.encode(), int(rounds))
        return hmac.compare_digest(actual.hex(), expected)
    except (ValueError, TypeError):
        return False


SCHEMA = '''
CREATE TABLE IF NOT EXISTS users (
 id TEXT PRIMARY KEY, username TEXT UNIQUE NOT NULL COLLATE NOCASE,
 password_hash TEXT NOT NULL, name TEXT NOT NULL, phone TEXT UNIQUE NOT NULL,
 role TEXT NOT NULL CHECK(role IN ('patient','doctor')), created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS sessions (
 token_hash TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
 expires_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS sms_codes (
 phone TEXT PRIMARY KEY, code_hash TEXT NOT NULL, expires_at REAL NOT NULL,
 issued_at REAL NOT NULL, attempts INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS conversations (
 id TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES users(id), title TEXT NOT NULL,
 created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS messages (
 id INTEGER PRIMARY KEY AUTOINCREMENT,
 conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
 role TEXT NOT NULL, content TEXT NOT NULL, image_ids TEXT NOT NULL DEFAULT '[]', mode TEXT,
 created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS uploads (
 id TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES users(id), name TEXT NOT NULL,
 modality TEXT NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL,
 path TEXT NOT NULL, mime TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS cases (
 id TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES users(id), data TEXT NOT NULL,
 created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS reports (
 id TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES users(id), case_id TEXT NOT NULL REFERENCES cases(id),
 data TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS risk (
 id TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES users(id), data TEXT NOT NULL,
 created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS treatments (
 id TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES users(id), data TEXT NOT NULL,
 created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS model_configs (
 owner_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE, data TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS drafts (
 id TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES users(id), data TEXT NOT NULL,
 version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS agent_runs (
 id TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES users(id), status TEXT NOT NULL,
 version INTEGER NOT NULL DEFAULT 1, data TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS agent_events (
 run_id TEXT NOT NULL REFERENCES agent_runs(id) ON DELETE CASCADE, seq INTEGER NOT NULL,
 data TEXT NOT NULL, PRIMARY KEY(run_id,seq));
CREATE TABLE IF NOT EXISTS consultations (
 id TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
 data TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS idx_consultations_owner ON consultations(owner_id,updated_at);
CREATE INDEX IF NOT EXISTS idx_agent_runs_owner ON agent_runs(owner_id,updated_at);
CREATE INDEX IF NOT EXISTS idx_drafts_owner ON drafts(owner_id,updated_at);
CREATE INDEX IF NOT EXISTS idx_conversations_owner ON conversations(owner_id,created_at);
CREATE INDEX IF NOT EXISTS idx_reports_owner ON reports(owner_id,created_at);
CREATE INDEX IF NOT EXISTS idx_sessions_expiry ON sessions(expires_at);
'''


class Database:
    def __init__(self, path: str | Path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.connection() as conn:
            conn.executescript(SCHEMA)
            columns = {row['name'] for row in conn.execute('PRAGMA table_info(messages)')}
            if 'mode' not in columns:
                conn.execute('ALTER TABLE messages ADD COLUMN mode TEXT')

    @contextmanager
    def connection(self):
        conn = sqlite3.connect(self.path, timeout=15)
        conn.row_factory = sqlite3.Row
        conn.execute('PRAGMA foreign_keys = ON')
        conn.execute('PRAGMA journal_mode = WAL')
        try:
            yield conn
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()

    def one(self, sql, params=()):
        with self.connection() as conn:
            row = conn.execute(sql, params).fetchone()
            return dict(row) if row else None

    def all(self, sql, params=()):
        with self.connection() as conn:
            return [dict(row) for row in conn.execute(sql, params).fetchall()]

    def execute(self, sql, params=()):
        with self.connection() as conn:
            return conn.execute(sql, params).rowcount

    def insert_json(self, table: str, owner_id: str, data: dict, case_id=None):
        assert table in {'cases', 'reports', 'risk', 'treatments'}
        data = {**data, 'id': new_id(), 'created_at': now()}
        args = (data['id'], owner_id, json.dumps(data, ensure_ascii=False), data['created_at'])
        if table == 'reports':
            self.execute('INSERT INTO reports(id,owner_id,data,created_at,case_id) VALUES (?,?,?,?,?)', (*args, case_id))
        else:
            self.execute(f'INSERT INTO {table}(id,owner_id,data,created_at) VALUES (?,?,?,?)', args)
        return data

    def json_list(self, table: str, owner_id: str):
        assert table in {'cases', 'reports', 'risk', 'treatments'}
        return [json.loads(row['data']) for row in self.all(f'SELECT data FROM {table} WHERE owner_id=? ORDER BY created_at DESC', (owner_id,))]

    def seed(self):
        if self.one('SELECT id FROM users WHERE username=?', ('student',)):
            return
        user_id = new_id()
        self.execute('INSERT INTO users VALUES (?,?,?,?,?,?,?)', (user_id, 'student', hash_password('Demo@2026'), '演示同学', '13800000000', 'doctor', now()))
        case = self.insert_json('cases', user_id, {'patient_name': '演示患者', 'age': 25, 'sex': '女', 'symptoms': '演示主诉：长时间使用屏幕后眼部不适', 'history': '演示数据，无真实患者信息', 'examination': '未提供检查', 'image_ids': [], 'analysis': None})
        self.insert_json('reports', user_id, {'case_id': case['id'], 'title': '演示患者 · 辅助问诊报告', 'patient_name': '演示患者', 'mode': 'demo', 'summary': '预置演示报告，用于展示报告查询和导出，不包含真实诊断。', 'markdown': '# 清眼辅助问诊报告\n\n**演示数据 · 非真实诊断**\n\n患者：演示患者\n\n本报告用于演示病例资料汇总、报告保存和导出流程。尚未进行医学图像推理，也不提供诊断或处方。\n\n## 资料摘要\n\n长时间使用屏幕后眼部不适。\n\n## 后续资料\n\n请补充症状持续时间、左右眼情况、视力变化和已有检查结果，供专业医师判断。'}, case_id=case['id'])

    def create_session(self, user_id: str, hours: int):
        token = secrets.token_urlsafe(32)
        self.execute('DELETE FROM sessions WHERE expires_at <= ?', (time.time(),))
        self.execute('INSERT INTO sessions VALUES (?,?,?)', (digest(token), user_id, time.time() + hours * 3600))
        return token
