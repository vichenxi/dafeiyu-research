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
        const wait = () => new Promise(r=>setTimeout(r,70));
        for(let i=0;i<45 && document.querySelector('#total')?.textContent==='—';i++) await wait();
        if(Number(document.querySelector('#total').textContent)!==count) return 'wrong total';
        if(!document.querySelector('.portrait img').naturalWidth) return 'missing portrait';
        document.querySelector('[data-page="events"]').click();
        for(let i=0;i<45 && !document.querySelector('details');i++) await wait();
        if(!document.querySelector('details')) return 'missing event list';
        const rows=await (await fetch('events.json')).json();
        const csv=await (await fetch('events.csv')).text();
        if(rows.length!==count || !csv.includes(rows[0].event_id)) return 'incorrect export';
        const q=document.querySelector('#query');
        q.value=rows[0].event_id;q.dispatchEvent(new Event('input'));
        for(let i=0;i<45;i++){await wait();if(document.querySelectorAll('details').length<count) break;}
        if(!document.querySelector('details pre')?.textContent.includes(rows[0].event_id)) return 'incorrect search';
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
