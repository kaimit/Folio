"""Local stand-in for Chat Completions and Messages. All test data is synthetic."""
import http.server, json, os, re, subprocess, sys, threading, time
class Model(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get('Content-Length',0))))
        anthropic = self.path.endswith('/messages')
        assert self.headers.get('x-api-key' if anthropic else 'authorization') == ('unit-test-only' if anthropic else 'Bearer unit-test-only')
        if self.path.startswith('/redirect/'):
            self.send_response(307);self.send_header('Location','/v1/chat/completions');self.end_headers();return
        if self.path.startswith('/bad/'):
            self.send_response(401);self.end_headers();return
        stream = body['stream']
        self.send_response(200)
        self.send_header('Content-type','text/event-stream' if stream else 'application/json')
        self.end_headers()
        def output(v): self.wfile.write(v.encode('utf-8'));self.wfile.flush()
        if self.path.startswith('/error/'):
            output('{"error":{"message":"invalid"}}');return
        reply = '本地测试通过' if not os.environ.get('FOLIO_QA') else '选文描写了一条从车站通往海边的路线。作者以白色小屋作为路标，写出了初见大海的瞬间。[第 1 页]'
        if os.environ.get('FOLIO_REGRESSION'):
            content = body['messages'][-1]['content']
            numbers = [int(n) for n in re.findall(r'\[第 (\d+) 页\]\n', content)]
            if content.endswith('test-crop'):
                print('Crop payload',repr(content[:350]),flush=True)
                assert numbers == [1] and '海岸笔记' in content and '潮汐之间' not in content
            elif content.endswith('test-all'):
                assert numbers == list(range(1,1201)) and 'Page 1200 of 1200' in content
            elif content.endswith('test-custom'):
                assert numbers == [1, *range(3,204),1200] and 'Page 1200 of 1200' in content
            else:
                assert content.endswith('test-selection') and '参'*56000+'尾注' in content
            if not content.endswith('test-crop'):
                assert len(content.encode()) > 132000
            print('Received',len(numbers),'page markers,',len(content.encode()),'bytes',flush=True)
            reply = 'verified'
        if stream:
            for chunk in [reply[:2],reply[2:]]:
                v = {'delta':{'text':chunk}} if anthropic else {'choices':[{'delta':{'content':chunk}}]}
                output('data: '+json.dumps(v,ensure_ascii=False)+'\n\n')
                time.sleep(.1)
            output('data: [DONE]\n\n')
        else:
            v = {'content':[{'text':reply}]} if anthropic else {'choices':[{'message':{'content':reply}}]}
            output(json.dumps(v,ensure_ascii=False))
with http.server.ThreadingHTTPServer(('127.0.0.1',0),Model) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    env = dict(os.environ,FOLIO_TEST_SERVER='http://127.0.0.1:'+str(server.server_port))
    try: sys.exit(subprocess.run(sys.argv[1:],env=env,timeout=70).returncode)
    finally: server.shutdown()
