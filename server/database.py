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
CREATE TABLE IF NOT EXISTS draft_history (
 draft_id TEXT NOT NULL REFERENCES drafts(id) ON DELETE CASCADE, version INTEGER NOT NULL,
 created_at TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY(draft_id,version));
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
CREATE INDEX IF NOT EXISTS idx_draft_history_created ON draft_history(draft_id,created_at);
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
            conn.execute(
                'INSERT OR IGNORE INTO draft_history(draft_id,version,created_at,data) '
                'SELECT id,version,updated_at,data FROM drafts'
            )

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
        self._insert_demo_records(user_id)

    @staticmethod
    def _demo_case_and_report():
        timestamp = now()
        case_id = new_id()
        case = {
            'id': case_id,
            'created_at': timestamp,
            'patient_name': '合成演示样例',
            'age': 25,
            'sex': '女',
            'symptoms': '长时间使用屏幕后双眼干涩',
            'history': '合成演示数据，无真实患者信息',
            'examination': '双眼视力 0.8；双眼眼压 16 mmHg；尚无其他检查记录',
            'image_ids': [],
            'analysis': None,
        }
        report = {
            'id': new_id(),
            'created_at': timestamp,
            'case_id': case_id,
            'schema_version': 2,
            'title': '合成演示样例 · 资料整理报告',
            'patient_name': case['patient_name'],
            'mode': 'demo',
            'summary': '预置合成样例，用于展示报告查询和导出，不包含真实诊断。',
            'case_snapshot': case,
            'markdown': (
                '# 清眼眼科资料整理报告\n\n**演示数据 · 非真实诊断**\n\n'
                '本报告用于演示病例资料汇总、报告保存和导出流程。未进行医学图像推理，也不提供诊断或处方。\n\n'
                '## 资料摘要\n\n长时间使用屏幕后双眼干涩。\n\n'
                '## 后续资料\n\n症状记录和检查数值为合成样例，请由专业人员结合实际检查复核。'
            ),
        }
        return case, report

    def _insert_demo_records(self, user_id: str):
        case, report = self._demo_case_and_report()
        self.execute(
            'INSERT INTO cases(id,owner_id,data,created_at) VALUES (?,?,?,?)',
            (case['id'], user_id, json.dumps(case, ensure_ascii=False), case['created_at']),
        )
        self.execute(
            'INSERT INTO reports(id,owner_id,case_id,data,created_at) VALUES (?,?,?,?,?)',
            (report['id'], user_id, case['id'], json.dumps(report, ensure_ascii=False), report['created_at']),
        )

    def reset_demo(self) -> list[str]:
        """Reset only the fixed demo account and return its old upload paths."""
        removed_upload_paths: list[str] = []
        with self.connection() as conn:
            account = conn.execute('SELECT id,phone FROM users WHERE username=?', ('student',)).fetchone()
            if account is None:
                return removed_upload_paths
            user_id, phone = account['id'], account['phone']
            removed_upload_paths = [row['path'] for row in conn.execute(
                'SELECT path FROM uploads WHERE owner_id=?', (user_id,)
            )]
            conn.execute('DELETE FROM sessions WHERE user_id=?', (user_id,))
            conn.execute('DELETE FROM sms_codes WHERE phone=?', (phone,))
            conn.execute('DELETE FROM reports WHERE owner_id=?', (user_id,))
            for table in ('risk', 'treatments', 'cases', 'drafts', 'agent_runs', 'consultations', 'conversations', 'uploads', 'model_configs'):
                conn.execute(f'DELETE FROM {table} WHERE owner_id=?', (user_id,))
            case, report = self._demo_case_and_report()
            conn.execute(
                'INSERT INTO cases(id,owner_id,data,created_at) VALUES (?,?,?,?)',
                (case['id'], user_id, json.dumps(case, ensure_ascii=False), case['created_at']),
            )
            conn.execute(
                'INSERT INTO reports(id,owner_id,case_id,data,created_at) VALUES (?,?,?,?,?)',
                (report['id'], user_id, case['id'], json.dumps(report, ensure_ascii=False), report['created_at']),
            )
        return removed_upload_paths

    def create_session(self, user_id: str, hours: int):
        token = secrets.token_urlsafe(32)
        self.execute('DELETE FROM sessions WHERE expires_at <= ?', (time.time(),))
        self.execute('INSERT INTO sessions VALUES (?,?,?)', (digest(token), user_id, time.time() + hours * 3600))
        return token
