"""Run the native core and the installed Codex backend against a loopback-only mock."""
import http.server
import json
import os
import pathlib
import queue
import subprocess
import sys
import tempfile
import threading

class Gateway(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, body, content_type='application/json'):
        self.send_response(status)
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.headers.get('Authorization') != 'Bearer fixture-key':
            return self.send(401, b'{}')
        pages = {
            '/v1/models': {'data': [{'id':'alpha'},{'id':'beta'}], 'has_more':True, 'last_id':'beta'},
            '/v1/models?after=beta': {'data':[{'id':'beta'},{'id':'gamma'}]},
        }
        self.send(200 if self.path in pages else 404, json.dumps(pages.get(self.path, {})).encode())

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if self.headers.get('Content-Encoding') == 'zstd':
            body = subprocess.check_output(['zstd','-d','-c'],input=body)
        data = json.loads(body)
        has_image = any(part.get('type') == 'input_image' for item in data.get('input', [])
                        if isinstance(item.get('content'), list) for part in item['content'])
        if not has_image:
            print("Fixture input content:", [[part.get('type') for part in item['content']]
                  for item in data.get('input', []) if isinstance(item.get('content'), list)], flush=True)
        self.server.received.append((self.path, self.headers.get('Authorization'), data.get('model'),
                                     data.get('reasoning', {}).get('effort'), has_image))
        message = {'type':'message','id':'msg_1','role':'assistant','status':'completed',
                   'content':[{'type':'output_text','text':'fixture-ok','annotations':[]}]}
        events = [
            {'type':'response.created','response':{'id':'resp_1'}},
            {'type':'response.output_item.added','output_index':0,'item':dict(message,content=[],status='in_progress')},
            {'type':'response.output_text.delta','output_index':0,'content_index':0,'item_id':'msg_1','delta':'fixture-ok'},
            {'type':'response.output_item.done','output_index':0,'item':message},
            {'type':'response.completed','response':{'id':'resp_1','status':'completed','output':[message]}},
        ]
        self.send(200,''.join('data: '+json.dumps(event)+'\n\n' for event in events).encode(),'text/event-stream')

def exercise(binary, root, endpoint):
    subprocess.run([binary,str(root),endpoint],check=True,timeout=45)
    # Retain Relay's real catalog and credential command, redirect only the test transport.
    config = root / 'codex' / 'config.toml'
    source = config.read_text()
    official = 'base_url = "https://api.openai.com/v1"'
    assert source.count(official) == 1
    config.write_text(source.replace(official, 'base_url = "' + endpoint + '"'))
    env = dict(os.environ,CODEX_HOME=str(root/'codex'))
    with (root/'rpc-errors.log').open('w') as log:
        proc = subprocess.Popen(['codex','app-server'],cwd=root,env=env,stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE,stderr=log,text=True,bufsize=1)
        messages = queue.Queue()
        def reader():
            for line in proc.stdout:
                messages.put(json.loads(line))
        threading.Thread(target=reader,daemon=True).start()
        def send(method,params=None,req=None):
            msg = {'method':method}
            if params is not None: msg['params']=params
            if req is not None: msg['id']=req
            proc.stdin.write(json.dumps(msg)+'\n');proc.stdin.flush()
        def reply(req):
            while True:
                msg=messages.get(timeout=20)
                if msg.get('id') == req:
                    assert 'error' not in msg,msg.get('error')
                    return msg['result']
        try:
            send('initialize',{'clientInfo':{'name':'codex_work_desktop','title':'Relay fixture','version':'1'}},1)
            reply(1);send('initialized')
            send('model/list',{'limit':100},2)
            rows=reply(2)['data']
            assert [m['id'] for m in rows] == ['gpt-6.2-astra','alpha'],[m['id'] for m in rows]
            assert rows[0]['inputModalities'] == ['text', 'image'], rows[0]
            assert [r['reasoningEffort'] for r in rows[0]['supportedReasoningEfforts']] == ['low', 'high']
            print('PASS — Codex model/list exposes exactly the two checked models, in order',flush=True)
            send('thread/start',{'cwd':str(root),'ephemeral':True,'model':'gpt-6.2-astra','sandbox':'read-only','approvalPolicy':'never'},3)
            thread=reply(3)['thread']['id']
            image = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAAGUlEQVR4nO3BMQEAAADCoPVP7WENoAAAAG4MIAABt9NlCQAAAABJRU5ErkJggg=='
            send('turn/start',{'threadId':thread,'effort':'high','input':[{'type':'text','text':'fixture ping'},
                                                                         {'type':'image','url':image}]},4)
            reply(4)
            while True:
                msg=messages.get(timeout=35)
                if msg.get('method')=='turn/completed':
                    assert msg['params']['turn']['status']=='completed',msg['params']['turn'].get('error')
                    break
        finally:
            proc.terminate()
            try: proc.wait(timeout=3)
            except subprocess.TimeoutExpired: proc.kill();proc.wait()

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as directory, http.server.ThreadingHTTPServer(('127.0.0.1',0),Gateway) as server:
        server.received=[]
        threading.Thread(target=server.serve_forever,daemon=True).start()
        exercise(sys.argv[1],pathlib.Path(directory),'http://127.0.0.1:%d/v1' % server.server_port)
        assert ('/v1/responses','Bearer fixture-key','gpt-6.2-astra','high',True) in server.received,server.received
        print('PASS — selected Astra model, high reasoning, image and file credential reached /v1/responses, turn completed')
