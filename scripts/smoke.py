"""Live local smoke test. Uses only a synthetic account and the supplied test image."""
import asyncio
import json
import secrets
from pathlib import Path
import httpx
from websockets.asyncio.client import connect

async def main():
    root=Path(__file__).resolve().parents[1]
    suffix=secrets.token_hex(4)
    with httpx.Client(base_url='http://127.0.0.1:8765/api', timeout=30) as c:
        response=c.post('/auth/register',json={'username':'verify_'+suffix,'password':'Verify@2026','name':'自动验收样例','phone':'139'+''.join(str(secrets.randbelow(10)) for _ in range(8)),'role':'doctor'})
        response.raise_for_status()
        token=response.json()['token']; c.headers['Authorization']='Bearer '+token
        assert c.patch('/auth/me',json={'role':'patient'}).json()['name']=='自动验收样例'
        with (root/'demo/synthetic-upload.png').open('rb') as f:
            response=c.post('/uploads',data={'modality':'fundus'},files={'file':('synthetic-upload.png',f,'image/png')})
        response.raise_for_status(); image_id=response.json()['id']
        response=c.post('/cases',json={'patient_name':'合成测试患者','age':22,'sex':'未知','symptoms':'合成流程测试，不代表真实症状','history':'无真实个人信息','examination':'仅流程验证','image_ids':[image_id]})
        response.raise_for_status(); case_id=response.json()['id']
        response=c.post(f'/cases/{case_id}/analyze',json={});response.raise_for_status(); assert response.json()['mode']=='demo'
        response=c.post(f'/cases/{case_id}/report',json={'supplement':'联调演示','disease':'待评估'});response.raise_for_status(); report_id=response.json()['id']
        assert c.post(f'/cases/{case_id}/report',json={'supplement':'联调演示','disease':'待评估'}).json()['id']==report_id
        for kind,extension in [('html','html'),('markdown','md')]:
            response=c.get(f'/reports/{report_id}/export',params={'format':kind});response.raise_for_status();(root/f'demo/report-example.{extension}').write_bytes(response.content)
        assert c.post('/risk',json={'report_id':report_id}).json()['mode']=='demo'
        assert c.post('/treatments',json={'question':'演示：如何整理就诊资料？'}).status_code==201
        conversation=c.post('/conversations',json={}).json()['id']
        async with connect(f'ws://127.0.0.1:8765/api/ws/chat?token={token}&conversation_id={conversation}') as ws:
            for question in ['演示：第一次咨询','演示：补充资料']:
                await ws.send(json.dumps({'text':question})); text=''
                while True:
                    event=json.loads(await ws.recv())
                    if event['type']=='delta':text+=event['text']
                    elif event['type']=='done':break
                    else:raise RuntimeError(event)
                assert text
        assert len(c.get(f'/conversations/{conversation}').json()['messages'])==4
        assert c.post('/auth/logout',json={}).status_code==200
        assert c.get('/reports').status_code==401
    print('PASS: registration, partial profile, Dio-compatible upload contract, image analysis, idempotent report, both exports, risk, treatment, two WS turns and logout.')

if __name__=='__main__': asyncio.run(main())
