import argparse, json, pathlib, threading, http.server
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
p.add_argument('--url', required=True)
p.add_argument('--out', default='geode-web/evidence')
a=p.parse_args()
out=pathlib.Path(a.out); out.mkdir(parents=True,exist_ok=True)
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header('Content-Type','text/html')
        self.send_header('Cross-Origin-Opener-Policy','same-origin')
        self.send_header('Cross-Origin-Embedder-Policy','require-corp')
        self.end_headers()
        self.wfile.write(b'<!doctype html><title>WebAssembly capability probe</title>')
    def log_message(self,*args): pass

s=http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler)
threading.Thread(target=s.serve_forever,daemon=True).start()
log=[]; report={}
try:
    with sync_playwright() as pw:
        browser=pw.chromium.launch(headless=True,args=['--use-gl=angle','--use-angle=swiftshader','--enable-unsafe-swiftshader'])
        page=browser.new_page(viewport={'width':1440,'height':1080})
        page.on('console',lambda m:log.append(f'{m.type}: {m.text}'))
        page.on('pageerror',lambda e:log.append(f'pageerror: {e}'))
        page.on('requestfailed',lambda r:log.append(f'requestfailed: {r.url}: {r.failure}'))
        page.goto(f'http://127.0.0.1:{s.server_port}')
        report['capabilities']=page.evaluate("""async () => {const gl=document.createElement('canvas').getContext('webgl2'); const wasm=await WebAssembly.instantiate(new Uint8Array([0,97,115,109,1,0,0,0]));return {wasm:!!wasm.instance,jspi:typeof WebAssembly.Suspending==='function'&&typeof WebAssembly.promising==='function',isolated:crossOriginIsolated,sharedMemory:typeof SharedArrayBuffer==='function',webgl2:!!gl,renderer:gl?.getParameter(gl.RENDERER)??null,unmaskedRenderer:gl?.getParameter(gl.getExtension('WEBGL_debug_renderer_info')?.UNMASKED_RENDERER_WEBGL??gl.RENDERER)??null}}""")
        print(json.dumps(report,indent=2),flush=True)
        if not all(report['capabilities'][k] for k in ['wasm','jspi','isolated','sharedMemory','webgl2']):
            raise RuntimeError('Required browser features missing')
        page.goto(a.url,wait_until='domcontentloaded',timeout=120000)
        page.screenshot(path=str(out/'landing.png'))
        start=page.get_by_role('button',name='Start',exact=True)
        start.wait_for(state='visible',timeout=300000)
        start.click(timeout=300000)
        page.locator('#fb').wait_for(state='visible',timeout=300000)
        page.wait_for_timeout(30000)
        page.screenshot(path=str(out/'boot-attempt.png'))
        report['runtime']='Start clicked and canvas visible; boot and guest execution require log or screenshot confirmation.'
        browser.close()
except Exception as e:
    report['error']=str(e)
    raise
finally:
    (out/'report.json').write_text(json.dumps(report,indent=2)+'\n')
    (out/'browser.log').write_text('\n'.join(log)+'\n')
    s.shutdown()
