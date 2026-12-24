import Foundation

/// Ready-made pads, one line each: name | bundle ids | left, right, bottom | buttons. A button is an action's name or "Title=keys".
struct PadTemplate: Identifiable {
    var name: String, apps: [String], layout: PadLayout
    var id: String { name }

    init?(_ line: String) {
        let p = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard p.count == 4 else { return nil }
        let s = p[2].split(separator: ",").compactMap { PadSlide(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
        let b = p[3].split(separator: ";").compactMap { t -> PadButton? in
            let q = t.trimmingCharacters(in: .whitespaces)
            if let k = PadKind(rawValue: q) { return PadButton(PadAction(k)) }
            guard let e = q.firstIndex(of: "=") else { return nil }
            let keys = String(q[q.index(after: e)...])
            return KeyCombo(keys) == nil ? nil : PadButton(PadAction(.keys, keys, String(q[..<e])))
        }
        guard s.count == 3, b.count == p[3].split(separator: ";").count, (1...PadLayout.most).contains(b.count) else { return nil }
        name = p[0]; apps = p[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        layout = PadLayout(app: apps.first ?? "", name: p[0], left: PadSlider(s[0]), right: PadSlider(s[1]), bottom: PadSlider(s[2]), buttons: b, shapes: [])
    }

    static let lines = """
    Claude | com.anthropic.claudefordesktop | scroll, volume, off | New chat=cmd+n; Search=cmd+k; Sidebar=cmd+shift+s; copy; paste
    ChatGPT | com.openai.chat | scroll, volume, off | New chat=cmd+n; Search=cmd+k; Sidebar=ctrl+cmd+s; copy; paste
    Codex | com.openai.codex | scroll, undo, off | New=cmd+n; copy; paste; undo; redo
    Safari | com.apple.Safari | scroll, zoom, tabs | back; forward; reload; newTab; closeTab; Reopen=cmd+shift+t; Reader=cmd+shift+r; Overview=cmd+shift+\\
    Chrome | com.google.Chrome | scroll, zoom, tabs | back; forward; reload; newTab; closeTab; Reopen=cmd+shift+t; Address=cmd+l
    Xcode | com.apple.dt.Xcode | scroll, undo, tabs | Run=cmd+r; Stop=cmd+.; Build=cmd+b; Test=cmd+u; Open=cmd+shift+o; Preview=cmd+opt+p
    VS Code | com.microsoft.VSCode | scroll, undo, tabs | Commands=cmd+shift+p; Open=cmd+p; Terminal=ctrl+`; Sidebar=cmd+b; Comment=cmd+/; Format=opt+shift+f
    Cursor | com.todesktop.230313mzl4w4u92 | scroll, undo, tabs | Agent=cmd+i; Edit=cmd+k; Open=cmd+p; Terminal=ctrl+`; Sidebar=cmd+b
    Terminal | com.apple.Terminal | scroll, zoom, tabs | newTab; closeTab; Clear=cmd+k; Stop=ctrl+c; copy; paste
    Finder | com.apple.finder | scroll, volume, tabs | back; forward; New folder=cmd+shift+n; Up=cmd+up; Info=cmd+i; Trash=cmd+delete; Hidden=cmd+shift+.
    Mail | com.apple.mail | scroll, volume, off | New=cmd+n; Reply=cmd+r; Reply all=cmd+shift+r; Send=cmd+shift+d; Archive=ctrl+cmd+a; Flag=cmd+shift+l
    Notes | com.apple.Notes | scroll, undo, off | New=cmd+n; Checklist=cmd+shift+l; Title=cmd+shift+t; Bold=cmd+b; Find=opt+cmd+f
    Messages | com.apple.MobileSMS | scroll, volume, off | New=cmd+n; Search=cmd+f; Reply=cmd+r; Emoji=ctrl+cmd+space
    Music | com.apple.Music | brightness, volume, track | previous; playPause; next; Mini player=cmd+opt+m; Search=cmd+f; lyrics
    Spotify | com.spotify.client | brightness, volume, track | previous; playPause; next; Shuffle=cmd+s; Repeat=cmd+r; Like=opt+shift+b; nextLook
    Photos | com.apple.Photos | brightness, zoom, off | Favourite=.; Edit=return; Rotate=cmd+r; Info=cmd+i; Full screen=ctrl+cmd+f
    Pages | com.apple.iWork.Pages | scroll, zoom, undo | Bold=cmd+b; Italic=cmd+i; Underline=cmd+u; copy; paste; Comment=cmd+shift+k
    Keynote | com.apple.iWork.Keynote | scroll, zoom, undo | Play=opt+cmd+p; New slide=shift+cmd+n; Group=opt+cmd+g; copy; paste
    Numbers | com.apple.iWork.Numbers | scroll, zoom, undo | Bold=cmd+b; copy; paste; Row=opt+down; Column=opt+right
    Final Cut Pro | com.apple.FinalCut | scroll, zoom, undo | Play=space; Cut=cmd+b; Select=a; Trim=t; Blade=b; Marker=m; Export=cmd+e
    Logic Pro | com.apple.logic10 | scroll, volume, undo | Play=space; Record=r; Cycle=c; Metronome=k; Mixer=x; Piano roll=p
    Figma | com.figma.Desktop | scroll, zoom, undo | Move=v; Frame=f; Text=t; Rectangle=r; Pen=p; Hand=h; Components=opt+2
    Photoshop | com.adobe.Photoshop | zoom, undo, off | Brush=b; Eraser=e; Move=v; Stamp=s; Smaller=[; Larger=]; Transform=cmd+t; New layer=cmd+shift+n
    Premiere Pro | com.adobe.PremierePro.25,com.adobe.PremierePro.26 | zoom, volume, undo | Play=space; Razor=c; Select=v; Ripple=b; Marker=m; In=i; Out=o; Export=cmd+m
    After Effects | com.adobe.AfterEffects | zoom, volume, undo | Preview=space; Position=p; Scale=s; Rotation=r; Opacity=t; Keyframes=u; Ease=f9
    Slack | com.tinyspeck.slackmacgap | scroll, volume, off | Jump=cmd+k; Unread=cmd+shift+a; Threads=cmd+shift+t; Search=cmd+g; back; forward
    Zoom | us.zoom.xos | brightness, volume, off | Mute=cmd+shift+a; Camera=cmd+shift+v; Share=cmd+shift+s; Chat=cmd+shift+h; Hand=opt+y; Leave=cmd+w
    Notion | notion.id | scroll, zoom, undo | New=cmd+n; Search=cmd+p; Sidebar=cmd+\\; back; forward; Dark mode=cmd+shift+l
    Word | com.microsoft.Word | scroll, zoom, undo | Bold=cmd+b; Italic=cmd+i; Underline=cmd+u; copy; paste; Comment=cmd+opt+a
    Excel | com.microsoft.Excel | scroll, zoom, undo | Sum=cmd+shift+t; Fill down=ctrl+d; Filter=cmd+shift+f; Edit=ctrl+u; copy; paste
    PowerPoint | com.microsoft.Powerpoint | scroll, zoom, undo | Play=cmd+shift+return; From here=cmd+return; New slide=cmd+shift+n; Group=opt+cmd+g; copy; paste
    Media | | brightness, volume, track | previous; playPause; next; mute
    Everyday | | brightness, volume, apps | copy; paste; undo; shotArea; missionControl
    Windows and Spaces | | desktops, apps, off | leftHalf; maximize; rightHalf; nextDisplay; missionControl; showDesktop
    Browsing | | scroll, zoom, tabs | back; forward; reload; newTab; closeTab
    Writing | | scroll, undo, off | cut; copy; paste; undo; redo; selectAll
    Reading | | scroll, zoom, off | Page up=pageup; Page down=pagedown; Find=cmd+f
    Screenshots | | brightness, volume, off | shotArea; shotScreen; shotTools
    Presenter | | brightness, volume, off | Back=left; Next=right; Black=b; displaySleep
    Video | | brightness, volume, track | Back 10 s=j; playPause; On 10 s=l; Full screen=f; mute
    Mac controls | | brightness, volume, keyboardLight | lock; displaySleep; spotlight; missionControl; showDesktop
    Minimal | | off, volume, off | playPause
    """
    static let all = lines.split(separator: "\n").compactMap { PadTemplate(String($0)) }
}
