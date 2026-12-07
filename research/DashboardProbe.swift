import AppKit
import WebKit

/// Runs only in the synthetic --smoke-test session.
final class DashboardProbe: NSObject, WKNavigationDelegate {
    private let browser = WKWebView(frame: NSRect(x:0,y:0,width:1100,height:780))
    private let window = NSWindow(contentRect: NSRect(x:0,y:0,width:1080,height:720), styleMask:[.titled], backing:.buffered, defer:false)
    let url: URL
    let expectedCount: Int
    private var finish: ((Bool) -> Void)?
    init(url: URL, expectedCount: Int) { self.url = url; self.expectedCount = expectedCount }
    func run(_ done: @escaping (Bool) -> Void) {
        finish = done
        window.title = "大肥鱼 · 模拟记录测试"
        window.contentView = browser
        window.center()
        window.orderFront(nil)
        browser.navigationDelegate = self
        browser.load(URLRequest(url:url))
        DispatchQueue.main.asyncAfter(deadline:.now()+20) { [weak self] in self?.complete(false) }
    }
    private func complete(_ success: Bool) {
        let done = finish
        finish = nil
        done?(success)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let script = """
        const wait = async predicate => {
            for(let i=0;i<50;i++){
                if(predicate()) return true;
                await new Promise(r=>setTimeout(r,60));
            }
            return false;
        };
        const get = async url => {
            const res=await fetch(url);
            if(!res.ok) throw Error(url+' '+res.status);
            return res.json();
        };
        const cards = id => [...document.querySelectorAll('#'+id+' article.moment')];
        const technical = /动画首次绘制|动画被打断|动画循环一轮|开始位移|event_payload/;
        if(!await wait(()=>cards('recent').length)) return 'missing recent moments';
        if(technical.test(document.querySelector('#recent').innerText)) return 'technical entry on home';
        if(!document.querySelector('.portrait img').naturalWidth) return 'missing portrait';
        document.querySelector('[data-page="events"]').click();
        if(!await wait(()=>cards('rows').length)) return 'missing interaction moments';
        const [day,rows,csv]=await Promise.all([get('api/moments'),get('events.json'),fetch('events.csv').then(r=>r.text())]);
        if(rows.length!==count || !csv.includes(rows[0].event_id) || !rows.some(r=>r.event_type==='animationDrawn')) return 'incorrect raw exports';
        const ids=cards('rows').map(c=>c.dataset.id);
        if(!ids.length || ids.some(id=>!day.moments.some(m=>m.id===id)) || technical.test(document.querySelector('#rows').innerText)) return 'incorrect timeline';
        const dailyURL=new URL(document.querySelector('#dayJSON').href);
        if(dailyURL.searchParams.get('day')!==day.day || (await get(dailyURL)).length!==count) return 'incorrect day export';
        const rawFeed=rows.find(r=>r.event_type==='feed');
        const linked=await get('api/moments?ref='+encodeURIComponent(rawFeed.event_id));
        const feed=linked.moments.find(m=>m.id===rawFeed.event_id || m.sourceIDs.includes(rawFeed.event_id));
        if(!feed || linked.day!==day.day || !feed.behavior) return 'unresolved action reference';
        const q=document.querySelector('#query');
        q.value=feed.title;q.dispatchEvent(new Event('input'));
        if(!await wait(()=>cards('rows').some(c=>c.dataset.id===feed.id) && cards('rows').length<ids.length)) return 'incorrect readable search';
        document.querySelector('[data-page="life"]').click();
        if(!await wait(()=>cards('behaviors').some(c=>c.dataset.id===feed.id))) return 'missing behavior';
        if(technical.test(document.querySelector('#behaviors').innerText)) return 'technical entry in behavior journal';
        document.querySelector('[data-page="affect"]').click();
        if(document.querySelector('#affect').hidden) return 'missing affect view';
        const status=await (await fetch('api/status')).json();
        return status.pad.length===3 && status.mode==='paused' ? 'ok' : 'missing PAD';
        """
        Task { @MainActor in
            do {
                let value = try await browser.callAsyncJavaScript(script, arguments:["count":expectedCount], in:nil, contentWorld:.page)
                print("Browser verification:", value ?? "nil")
                guard value as? String == "ok" else { complete(false); return }
                _ = try await browser.evaluateJavaScript("navigate('home')")
                try await Task.sleep(nanoseconds: 350_000_000)
                if let output = ProcessInfo.processInfo.environment["FISH_TEST_PREVIEW"] {
                    let image = try await browser.takeSnapshot(configuration:nil)
                    if let data = image.tiffRepresentation, let rep = NSBitmapImageRep(data:data) {
                        try rep.representation(using:.png, properties:[:])?.write(to:URL(fileURLWithPath:output))
                    }
                }
                complete(true)
            } catch { print("Browser verification failed:",error); complete(false) }
        }
    }
}
