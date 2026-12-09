import Foundation

// The interactive report: one self-contained HTML file (inline CSS and script, photos embedded as
// JPEG data) that opens in any browser with nothing to download. Black and white, like the app. A
// search bar that stays at the top finds and highlights every mention across rooms, items, comments
// and changes ("kitchen", "scratch"); a room index; photos that open full size; and a Changes tab
// when there is an ingoing report to compare with. The page also carries the structured export
// (InspectionExport) so the Beleef server can take it in later. Built from data only, so the page and
// its search index are tested with `swift test`; the phone supplies the photos.

public enum ReportWebPage {
    /// One thing the search can find: an element of the page and all the words it holds.
    public struct SearchEntry: Codable, Equatable, Sendable {
        /// The element's id on the page.
        public var id: String
        /// "report" or "changes".
        public var tab: String
        /// The room or area it is in.
        public var area: String
        /// Lower-case words: room, item, ticks, comments, change kind, inspections.
        public var text: String
    }

    // MARK: Search index

    static func tick(_ t: Tri, _ yes: String, _ no: String) -> String {
        switch t {
        case .yes: return yes
        case .no: return no
        case .notApplicable: return "n/a"
        case .unset: return ""
        }
    }

    static func stateWords(_ s: ExportState?) -> String {
        guard let s else { return "" }
        return [tick(s.clean, "clean", "not clean dirty"), tick(s.undamaged, "undamaged", "damaged"), tick(s.working, "working", "not working"),
                s.comment, s.tenantComment].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func itemDOMID(_ area: String, _ item: String) -> String { "i-" + area + "--" + item }
    static func areaDOMID(_ area: String) -> String { "a-" + area }
    static func changeDOMID(_ index: Int) -> String { "c-\(index)" }

    /// Everything the search bar looks through, one entry per item, area note and change.
    public static func searchIndex(_ e: InspectionExport) -> [SearchEntry] {
        var out: [SearchEntry] = []
        if let routine = e.report.routineAreas {
            for a in routine where !a.notApplicable {
                let text = [a.name, a.note, a.needsWork == .yes ? "needs work" : "", a.changed == .yes ? "changed" : "",
                            a.bondClaim == .yes ? "bond claim" : ""].joined(separator: " ")
                out.append(SearchEntry(id: itemDOMID(a.key, "note"), tab: "report", area: a.name, text: squash(text)))
            }
        }
        for area in e.report.areas where !area.notApplicable && e.report.routineAreas == nil {
            for item in area.items where !item.notApplicable {
                let captions = item.photoIDs.compactMap { id in e.photos.first { $0.id == id }?.caption }.joined(separator: " ")
                let text = [area.name, item.name, stateWords(item.start), stateWords(item.end), item.notInspected ? "not inspected" : "", captions]
                    .joined(separator: " ")
                out.append(SearchEntry(id: itemDOMID(area.key, item.key), tab: "report", area: area.name, text: squash(text)))
            }
        }
        for (n, c) in e.changes.enumerated() {
            let sides = [c.before, c.after, c.firstSeen].compactMap { $0 }
            let text = [c.area, c.item ?? "", c.kind.title, c.terms.joined(separator: " ")] + sides.map { "\($0.point.label) \($0.text)" }
            out.append(SearchEntry(id: changeDOMID(n), tab: "changes", area: c.area, text: squash(text.joined(separator: " "))))
        }
        return out
    }

    /// Lower case, single spaces, "/" read as a space so "walls/picture hooks" finds "walls".
    static func squash(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    // MARK: The page

    /// Escapes text for HTML.
    public static func esc(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(ch)
            }
        }
        return out
    }

    /// JSON that is safe inside a <script> element.
    static func scriptJSON(_ data: Data?) -> String {
        guard let data, let s = String(data: data, encoding: .utf8) else { return "null" }
        // "<" only appears inside JSON strings, where \u003c means the same and can't close the element.
        return s.replacingOccurrences(of: "<", with: "\\u003c")
    }

    static func title(_ t: String) -> String { t.prefix(1).uppercased() + t.dropFirst() }

    /// The whole page. `photo` gives a photo's data URI ("data:image/jpeg;base64,…"), or nil to leave
    /// a grey box; each photo is stored once however many places show it.
    public static func html(_ e: InspectionExport, photo: (ExportPhoto) -> String?) -> String {
        var photoData: [String: String] = [:]
        for p in e.photos { if let uri = photo(p) { photoData[p.id.uuidString] = uri } }
        let index = searchIndex(e)
        let hasChanges = !e.changes.isEmpty
        var body = header(e)
        body += "<div class=\"bar\"><input id=\"q\" type=\"search\" placeholder=\"Search rooms, items, comments: kitchen, scratch\" autocomplete=\"off\">"
        body += "<div class=\"tabs\"><button class=\"tab on\" data-tab=\"report\">Report</button>"
        if hasChanges { body += "<button class=\"tab\" data-tab=\"changes\">Changes (\(e.changes.count))</button>" }
        body += "</div><div id=\"count\" class=\"muted\"></div></div>"
        body += "<main><section id=\"tab-report\" class=\"pane\">" + roomIndex(e) + reportBody(e) + "</section>"
        if hasChanges { body += "<section id=\"tab-changes\" class=\"pane\" hidden>" + changesBody(e) + "</section>" }
        body += "</main><div id=\"zoom\" hidden><img alt=\"\"><div id=\"zcap\"></div></div>"
        let indexJSON = scriptJSON(try? JSONEncoder().encode(index))
        let photosJSON = scriptJSON(try? JSONSerialization.data(withJSONObject: photoData, options: [.sortedKeys]))
        let dataJSON = scriptJSON(e.json())
        return """
        <!DOCTYPE html>
        <html lang="en"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="generator" content="\(esc(e.generator))">
        <title>\(esc(e.report.address)) · \(esc(e.report.title))</title>
        <style>\(css)</style></head>
        <body>\(body)
        <script type="application/json" id="beleef-index">\(indexJSON)</script>
        <script type="application/json" id="beleef-photos">\(photosJSON)</script>
        <script type="application/json" id="beleef-data">\(dataJSON)</script>
        <script>\(script)</script>
        </body></html>
        """
    }

    static func header(_ e: InspectionExport) -> String {
        let r = e.report
        var s = "<header><div class=\"brand\">Beleef</div><h1>\(esc(r.address.isEmpty ? "Property" : r.address))</h1>"
        s += "<div class=\"sub\">\(esc(r.title)) · \(esc(r.label)) · \(esc(Comparison.dateText(r.createdAt)))</div>"
        var facts: [String] = []
        if let by = r.inspectedBy, !by.isEmpty { facts.append("Inspected by " + by) }
        if !r.tenants.isEmpty { facts.append("Tenants: " + r.tenants.joined(separator: ", ")) }
        if let f = r.finalisedAt { facts.append("Finalised " + Comparison.dateText(f)) }
        if !facts.isEmpty { s += "<div class=\"muted\">\(esc(facts.joined(separator: " · ")))</div>" }
        if let p = e.property, p.inspections.count > 1 {
            s += "<div class=\"timeline\">" + p.inspections.map { i in
                "<span class=\"\(i.reportID == r.id ? "pt on" : "pt")\">\(esc(i.label)) <small>\(esc(Comparison.dateText(i.date)))</small></span>"
            }.joined(separator: "<span class=\"arrow\">→</span>") + "</div>"
        }
        if let hash = r.finalHash { s += "<div class=\"muted small\">Report fingerprint (SHA-256): \(esc(hash))</div>" }
        return s + "</header>"
    }

    static func roomIndex(_ e: InspectionExport) -> String {
        let names: [(String, String)]
        if let routine = e.report.routineAreas {
            names = routine.filter { !$0.notApplicable }.map { ($0.key, $0.name) }
        } else {
            names = e.report.areas.filter { !$0.notApplicable }.map { ($0.key, $0.name) }
        }
        guard names.count > 1 else { return "" }
        return "<nav class=\"rooms\">" + names.map { "<a href=\"#\(areaDOMID($0.0))\">\(esc($0.1))</a>" }.joined() + "</nav>"
    }

    static func img(_ id: UUID, _ e: InspectionExport) -> String {
        let p = e.photos.first { $0.id == id }
        let cap = p.map { [$0.label, $0.caption, $0.takenAt.map(Comparison.dateText) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") } ?? ""
        return "<img class=\"ph\" data-p=\"\(id.uuidString)\" data-cap=\"\(esc(cap))\" alt=\"\(esc(cap))\" loading=\"lazy\">"
    }

    static func photos(_ ids: [UUID], _ e: InspectionExport) -> String {
        guard !ids.isEmpty else { return "" }
        return "<div class=\"photos\">" + ids.map { img($0, e) }.joined() + "</div>"
    }

    static func ticks(_ s: ExportState?, heading: String) -> String {
        guard let s else { return "" }
        func cell(_ name: String, _ t: Tri) -> String {
            guard t != .unset else { return "" }
            return "<span class=\"t \(t == .no ? "no" : "")\">\(name) \(t.letter)</span>"
        }
        var out = "<div class=\"state\"><span class=\"muted small\">\(esc(heading))</span>"
        out += cell("Clean", s.clean) + cell("Undamaged", s.undamaged) + cell("Working", s.working)
        if !s.comment.isEmpty { out += "<p>\(esc(s.comment))</p>" }
        if !s.tenantComment.isEmpty { out += "<p class=\"muted\">Tenant: \(esc(s.tenantComment))</p>" }
        return out + "</div>"
    }

    static func reportBody(_ e: InspectionExport) -> String {
        var s = ""
        if let routine = e.report.routineAreas {
            for a in routine where !a.notApplicable {
                var flags: [String] = []
                if a.changed == .yes { flags.append("Changed since last inspection") }
                if a.needsWork == .yes { flags.append("Needs work") }
                if a.bondClaim == .yes { flags.append("Potential bond claim") }
                s += "<section class=\"area\" id=\"\(areaDOMID(a.key))\"><h2>\(esc(a.name))</h2>"
                s += "<div class=\"item\" id=\"\(itemDOMID(a.key, "note"))\">"
                if !flags.isEmpty { s += "<div class=\"flags\">" + flags.map { "<span class=\"badge\">\(esc($0))</span>" }.joined() + "</div>" }
                s += "<p>\(esc(a.note))</p>" + photos(a.photoIDs, e) + "</div></section>"
            }
            if let rec = e.report.recommendations, !rec.isEmpty {
                s += "<section class=\"area\"><h2>Recommendations</h2><p class=\"pre\">\(esc(rec))</p></section>"
            }
            return s
        }
        let outgoing = e.report.kind == .outgoing
        for area in e.report.areas where !area.notApplicable {
            s += "<section class=\"area\" id=\"\(areaDOMID(area.key))\"><h2>\(esc(area.name))</h2>"
            for item in area.items where !item.notApplicable {
                s += "<div class=\"item\" id=\"\(itemDOMID(area.key, item.key))\"><h3>\(esc(title(item.name)))</h3>"
                if item.notInspected { s += "<span class=\"badge\">Not inspected</span>" }
                if outgoing {
                    s += "<div class=\"two\">" + ticks(item.start, heading: "Start of tenancy") + ticks(item.end, heading: "End of tenancy") + "</div>"
                } else {
                    s += ticks(item.start, heading: "")
                }
                s += photos(item.photoIDs, e) + "</div>"
            }
            if !area.photoIDs.isEmpty { s += "<div class=\"item loose\">" + photos(area.photoIDs, e) + "</div>" }
            s += "</section>"
        }
        return s
    }

    static func side(_ c: ChangeSide?, _ heading: String, _ e: InspectionExport) -> String {
        guard let c else { return "<div class=\"side\"><div class=\"muted small\">\(esc(heading))</div><p class=\"muted\">Nothing recorded</p></div>" }
        var s = "<div class=\"side\"><div class=\"muted small\">\(esc(heading)): \(esc(c.point.label)), \(esc(Comparison.dateText(c.point.date)))</div>"
        s += "<p>\(esc(c.text.isEmpty ? "Nothing written" : c.text))</p>"
        s += photos(c.photos.map(\.id), e)
        if c.roomPhotos, !c.photos.isEmpty { s += "<div class=\"muted small\">Photos of the room</div>" }
        return s + "</div>"
    }

    static func changesBody(_ e: InspectionExport) -> String {
        var s = "<div class=\"filters\">"
        for f in ChangeFilter.allCases {
            s += "<button class=\"f\(f == .all ? " on" : "")\" data-f=\"\(f.rawValue)\">\(esc(f.title))</button>"
        }
        s += "</div>"
        var lastArea = ""
        for (n, c) in e.changes.enumerated() {
            if c.area != lastArea {
                if !lastArea.isEmpty { s += "</section>" }
                s += "<section class=\"area\"><h2>\(esc(c.area))</h2>"
                lastArea = c.area
            }
            let group = c.kind.isDamage ? "newDamage" : (c.kind == .cleaning ? "cleaning" : "other")
            s += "<div class=\"item change\" id=\"\(changeDOMID(n))\" data-k=\"\(group)\">"
            s += "<h3>\(esc(c.item.map(title) ?? c.area))</h3><span class=\"badge \(c.kind.isDamage ? "dmg" : "")\">\(esc(c.summary))</span>"
            s += "<div class=\"muted small\">\(esc(c.betweenText(Comparison.dateText)))</div>"
            if c.baselineMissing { s += "<div class=\"muted small\">Not recorded at the earlier inspection.</div>" }
            if let why = c.aiReason { s += "<div class=\"muted small\">AI check: \(esc(why))</div>" }
            s += "<div class=\"two\">" + side(c.before, "Before", e) + side(c.after, "After", e) + "</div>"
            if let seen = c.firstSeen { s += "<div class=\"seen\">" + side(seen, "First seen", e) + "</div>" }
            s += "</div>"
        }
        if !lastArea.isEmpty { s += "</section>" }
        return s
    }

    static let css = """
    *{box-sizing:border-box}body{margin:0;font:15px/1.45 -apple-system,BlinkMacSystemFont,"Helvetica Neue",Arial,sans-serif;color:#121214;background:#f6f4f0}
    header{padding:28px 18px 14px;max-width:920px;margin:0 auto}.brand{font-weight:700;letter-spacing:.14em;text-transform:uppercase;font-size:12px}
    h1{font-size:26px;margin:6px 0 2px}h2{font-size:19px;margin:0 0 10px}h3{font-size:15px;margin:0 0 4px}.sub{font-weight:600}
    .muted{color:#737378}.small{font-size:12px}.pre{white-space:pre-wrap}
    .bar{position:sticky;top:0;z-index:5;background:#fff;border-bottom:1px solid rgba(0,0,0,.08);padding:10px 18px}
    .bar>*{max-width:920px;margin-left:auto;margin-right:auto}
    #q{display:block;width:100%;font-size:16px;padding:11px 14px;border:1px solid rgba(0,0,0,.15);border-radius:12px;background:#f6f4f0}
    .tabs{display:flex;gap:8px;margin-top:8px}.tab,.f{border:1px solid rgba(0,0,0,.15);background:#fff;border-radius:99px;padding:6px 14px;font:inherit;cursor:pointer}
    .tab.on,.f.on{background:#121214;color:#fff;border-color:#121214}#count{font-size:12px;margin-top:6px;min-height:14px}
    main{max-width:920px;margin:0 auto;padding:12px 12px 60px}.rooms{display:flex;flex-wrap:wrap;gap:6px;margin:4px 0 14px}
    .rooms a{color:#121214;text-decoration:none;border:1px solid rgba(0,0,0,.12);background:#fff;border-radius:99px;padding:4px 11px;font-size:13px}
    .area{background:#fff;border:1px solid rgba(0,0,0,.08);border-radius:18px;padding:16px;margin:0 0 12px;scroll-margin-top:130px}
    .item{border-top:1px solid rgba(0,0,0,.07);padding:10px 0}.area h2+.item,.filters+.area .item:first-of-type{border-top:0}
    .t{display:inline-block;font-size:12px;border:1px solid rgba(0,0,0,.12);border-radius:6px;padding:1px 6px;margin:2px 4px 2px 0}
    .t.no{background:#121214;color:#fff}.state p{margin:4px 0}.two{display:grid;grid-template-columns:1fr 1fr;gap:12px}
    @media(max-width:560px){.two{grid-template-columns:1fr}}
    .badge{display:inline-block;font-size:12px;font-weight:600;border:1px solid #121214;border-radius:99px;padding:1px 9px;margin:0 6px 4px 0}
    .badge.dmg{background:#121214;color:#fff}.side{background:#f6f4f0;border-radius:12px;padding:10px}.side p{margin:4px 0}
    .seen{margin-top:10px}.photos{display:flex;flex-wrap:wrap;gap:6px;margin-top:6px}
    .ph{width:120px;height:90px;object-fit:cover;border-radius:8px;background:#e6e4e0;cursor:zoom-in}
    .filters{display:flex;gap:8px;margin:2px 0 12px}mark{background:#121214;color:#fff;border-radius:3px;padding:0 2px}
    #zoom{position:fixed;inset:0;background:rgba(0,0,0,.92);z-index:20;display:flex;flex-direction:column;align-items:center;justify-content:center;cursor:zoom-out}
    #zoom[hidden]{display:none}#zoom img{max-width:96vw;max-height:84vh}#zcap{color:#fff;font-size:13px;margin-top:10px;padding:0 16px;text-align:center}
    .timeline{margin:10px 0 4px;font-size:13px}.pt{display:inline-block;border:1px solid rgba(0,0,0,.15);border-radius:99px;padding:2px 10px;background:#fff}
    .pt.on{background:#121214;color:#fff}.arrow{margin:0 6px;color:#737378}.hide{display:none}
    """

    static let script = """
    (function(){
    var P=JSON.parse(document.getElementById('beleef-photos').textContent||'{}');
    var I=JSON.parse(document.getElementById('beleef-index').textContent||'[]');
    document.querySelectorAll('img.ph').forEach(function(im){var d=P[im.getAttribute('data-p')];if(d)im.src=d;});
    var tab='report',filt='all';
    function show(t){tab=t;document.querySelectorAll('.tab').forEach(function(b){b.classList.toggle('on',b.dataset.tab===t);});
    document.querySelectorAll('.pane').forEach(function(p){p.hidden=p.id!=='tab-'+t;});run();}
    document.querySelectorAll('.tab').forEach(function(b){b.onclick=function(){show(b.dataset.tab);};});
    document.querySelectorAll('.f').forEach(function(b){b.onclick=function(){filt=b.dataset.f;
    document.querySelectorAll('.f').forEach(function(x){x.classList.toggle('on',x===b);});run();};});
    function unmark(root){root.querySelectorAll('mark').forEach(function(m){var t=document.createTextNode(m.textContent);m.parentNode.replaceChild(t,m);});root.normalize();}
    function mark(root,words){if(!words.length)return;var re=new RegExp('('+words.map(function(w){return w.replace(/[.*+?^${}()|[\\]\\\\]/g,'\\\\$&');}).join('|')+')','gi');
    var w=document.createTreeWalker(root,NodeFilter.SHOW_TEXT,null),n,list=[];while((n=w.nextNode()))list.push(n);
    list.forEach(function(t){if(!re.test(t.nodeValue))return;re.lastIndex=0;var f=document.createDocumentFragment(),s=t.nodeValue,last=0;
    s.replace(re,function(m,g,i){f.appendChild(document.createTextNode(s.slice(last,i)));var k=document.createElement('mark');k.textContent=m;f.appendChild(k);last=i+m.length;});
    f.appendChild(document.createTextNode(s.slice(last)));t.parentNode.replaceChild(f,t);});}
    var q=document.getElementById('q'),count=document.getElementById('count');
    function run(){var words=q.value.toLowerCase().replace(/\\//g,' ').split(/\\s+/).filter(Boolean);unmark(document.querySelector('main'));
    var hits={report:0,changes:0};
    I.forEach(function(e){var el=document.getElementById(e.id);if(!el)return;
    var ok=words.every(function(w){return e.text.indexOf(w)>=0;});
    if(e.tab==='changes'&&filt!=='all'&&el.dataset.k!==filt)ok=false;
    el.classList.toggle('hide',!ok);if(ok){hits[e.tab]++;if(words.length)mark(el,words);}});
    document.querySelectorAll('.area').forEach(function(a){var items=a.querySelectorAll('.item:not(.loose)');if(!items.length)return;
    var any=false;items.forEach(function(i){if(!i.classList.contains('hide'))any=true;});a.classList.toggle('hide',!any);});
    count.textContent=words.length?(hits.report+' in the report'+(document.getElementById('tab-changes')?', '+hits.changes+' in changes':'')):'';}
    q.addEventListener('input',run);
    var z=document.getElementById('zoom');
    document.addEventListener('click',function(ev){var t=ev.target;if(t.classList&&t.classList.contains('ph')&&t.src){
    z.querySelector('img').src=t.src;document.getElementById('zcap').textContent=t.dataset.cap||'';z.hidden=false;}});
    z.onclick=function(){z.hidden=true;};
    document.addEventListener('keydown',function(ev){if(ev.key==='Escape')z.hidden=true;});
    if(location.hash==='#changes'&&document.getElementById('tab-changes'))show('changes');
    })();
    """
}
