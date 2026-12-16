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
        const attention = document.querySelector('#attentionInfo').textContent;
        if(!['正常陪伴','自言自语','30 分钟','主动邀玩','90–120 分钟'].every(label=>attention.includes(label))) return 'missing companion preferences';
        const health = document.querySelector('#healthRows').textContent;
        if(!['本机心跳','研究记录','生活节拍','角色日记','对话请求','对话自检','生活节拍自检','日记自检'].every(label=>health.includes(label))
           || !document.querySelector('#studyInfo').textContent.includes('截止')) return 'missing health or cutoff';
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
        // Two early feeds prepare the positive-mood run. The home journal
        // deliberately lists only the 12 newest moments, so check a recent feed.
        const rawFeed=rows.filter(r=>r.event_type==='feed').sort((a,b)=>Number(b.sequence_no)-Number(a.sequence_no))[0];
        const walks=day.moments.filter(m=>m.title==='全屏小跑');
        if(walks.length!==1 || !walks[0].behavior.includes('回到了屏幕下沿')) return 'missing excursion return';
        if(!day.moments.some(m=>m.title==='沿屏幕下沿散步')) return 'missing horizontal walk';
        if(!document.querySelector('#roamStatus').textContent.includes('下沿')) return 'missing route status';
        const linked=await get('api/moments?ref='+encodeURIComponent(rawFeed.event_id));
        const feed=linked.moments.find(m=>m.id===rawFeed.event_id || m.sourceIDs.includes(rawFeed.event_id));
        if(!feed || linked.day!==day.day || !feed.behavior) return 'unresolved action reference';
        const q=document.querySelector('#query');
        q.value=feed.title;q.dispatchEvent(new Event('input'));
        if(!await wait(()=>cards('rows').some(c=>c.dataset.id===feed.id) && cards('rows').length<ids.length)) return 'incorrect readable search';
        const feedCard=()=>cards('rows').find(c=>c.dataset.id===feed.id);
        const restore=()=>document.querySelector('#excludedList .privacy-button');
        const hide=feedCard().querySelector('.privacy-button');
        if(!hide) return 'missing exclusion control';
        hide.click();
        if(!await wait(()=>!feedCard() && restore())) return 'exclusion not shown';
        const filtered=await get('events.json');
        const filteredDay=await fetch(document.querySelector('#dayCSV').href).then(r=>r.text());
        if(filtered.some(r=>r.event_id===feed.id || r.parent_event_id===feed.id) || filteredDay.includes(feed.id)) return 'excluded action exported';
        document.querySelector('#privacy').open=true;
        restore().click();
        if(!await wait(()=>feedCard() && !restore()) || (await get('events.json')).length!==count) return 'restore failed';

        document.querySelector('[data-page="life"]').click();
        if(!await wait(()=>cards('behaviors').some(c=>c.dataset.id===feed.id))) return 'missing behavior';
        if(technical.test(document.querySelector('#behaviors').innerText)) return 'technical entry in behavior journal';
        if(!await wait(()=>document.querySelector("#bookPage").textContent.includes("8 页") &&
             [...document.querySelectorAll("#pastimes img")].filter(x=>x.complete && x.naturalWidth>0).length===3)) return 'missing hobby shelf';
        if(!document.querySelector('[data-hobby="knowledge"]').hidden) return 'network opt-in missing';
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
                let previewShelf = ProcessInfo.processInfo.environment["FISH_TEST_SHELF"] != nil
                _ = try await browser.evaluateJavaScript(previewShelf ? "navigate('life')" : "navigate('home')")
                try await Task.sleep(nanoseconds: 350_000_000)
                if let output = ProcessInfo.processInfo.environment["FISH_TEST_PREVIEW"] {
                    if previewShelf {
                        _ = try await browser.evaluateJavaScript("document.getElementById('pastimes').scrollIntoView();true")
                        try await Task.sleep(nanoseconds:200_000_000)
                    }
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
