import SwiftUI
import UIKit

// 색 — 웹 대시보드(관제실) static/tokens.css 의 Emerald Noir (안드로이드 Ui.kt 의 C 와 같은 값).
//   브랜드층 accent·dim·border·gold / 의미층 green·lemon·amber·claude·violet·red — 상태는 카드 배경 물듦과 작은 아이콘으로만.
// 라이트·다크는 UIColor 동적 색 — 테마 순환(시스템 → 밝게 → 어둡게)은 루트의 preferredColorScheme 가 맡는다.

private func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { tc in
        let v = tc.userInterfaceStyle == .dark ? dark : light
        return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    })
}

enum C {
    static let accent = dyn(0x0F5132, 0x3CC492)
    static let gold = dyn(0x7D6740, 0xC4A575)
    static let dim = dyn(0x555C5B, 0x98A49E)
    static let border = dyn(0xC3CCC7, 0x243128)
    static let green = dyn(0x1A7F3C, 0x5ED18A)
    static let lemon = dyn(0x7A6A12, 0xDFC95F)
    static let amber = dyn(0x8A6100, 0xD9AE45)
    static let claude = dyn(0xA8501F, 0xD9855F)
    static let violet = dyn(0x5B45C9, 0xA394F0)
    static let red = dyn(0xC4322C, 0xEF6157)
    static let amberText = dyn(0x6B4C00, 0xE6C97E)
    static let bg = dyn(0xFBFCFB, 0x0A0F0D)
    static let panel = dyn(0xF2F5F3, 0x101714)
    static let panel2 = dyn(0xE7EBE8, 0x17201C)
    static let sunken = dyn(0xEEF2EF, 0x070B09)
    static let raised = dyn(0xFFFFFF, 0x1B2521)
    static let text = dyn(0x16201B, 0xE8EEEA)
    static let textCode = dyn(0x16201B, 0xC4D0CA)
    static let onAccent = dyn(0xFFFFFF, 0x03150E)
    static let groupFallback = dyn(0x8A948F, 0x3B4A43)

    static var accentTint: Color { accent.opacity(0.12) }
    static var amberTint: Color { amber.opacity(0.16) }
    static var amberLine: Color { amber.opacity(0.45) }
    static var redTint: Color { red.opacity(0.10) }
    static var me: Color { accentTint }
}

func statusColor(_ s: String?) -> Color {
    switch s {
    case "permission", "question": return C.amber
    case "running": return C.green
    case "workflow": return C.violet
    case "background": return C.lemon
    case "waiting": return C.claude
    case "unknown": return C.red
    default: return C.dim
    }
}

/** 카드 배경 물듦 — board.css .bcard.<상태> 와 같은 농도. */
func statusTint(_ s: String?) -> Color {
    switch s {
    case "running": return C.green.opacity(0.13)
    case "permission", "question": return C.amber.opacity(0.16)
    case "workflow": return C.violet.opacity(0.15)
    case "background": return C.lemon.opacity(0.17)
    case "waiting": return C.claude.opacity(0.09)
    case "unknown": return C.red.opacity(0.12)
    default: return .clear
    }
}

let STATUS_HEAD: [String: String] = ["running": "작업 중", "permission": "권한 대기", "question": "질문 대기",
    "workflow": "워크플로 진행", "background": "뒤에서 진행", "waiting": "입력 대기", "idle": "유휴", "unknown": "판정 불가"]

/** 안드로이드가 쓰는 lucide 이름 → SF Symbol. */
let ICON: [String: String] = [
    "loader-circle": "arrow.triangle.2.circlepath", "lock-keyhole": "lock.fill", "workflow": "flowchart",
    "zap": "bolt.fill", "circle-dot": "smallcircle.filled.circle", "moon": "moon.fill",
    "circle-question-mark": "questionmark.circle", "app-window": "macwindow", "house": "house",
    "search": "magnifyingglass", "folder": "folder", "layers": "square.stack.3d.up", "globe": "globe",
    "square-terminal": "terminal", "pin": "pin.fill", "bot": "cpu", "plus": "plus", "sun": "sun.max",
]
let STATUS_ICON: [String: String] = ["running": "loader-circle", "permission": "lock-keyhole", "question": "lock-keyhole",
    "workflow": "workflow", "background": "zap", "waiting": "circle-dot", "idle": "moon", "unknown": "circle-question-mark"]

struct Lic: View {
    let name: String
    var color: Color = C.dim
    var size: CGFloat = 16
    var spin = false
    @State private var angle = 0.0
    var body: some View {
        Image(systemName: ICON[name] ?? name)
            .font(.system(size: size * 0.82, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(angle))
            .onAppear {
                if spin { withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { angle = 360 } }
            }
    }
}

struct StatusIcon: View {
    let s: String?
    var size: CGFloat = 16
    var body: some View { Lic(name: STATUS_ICON[s ?? ""] ?? "circle-question-mark", color: statusColor(s), size: size, spin: s == "running") }
}

/** cmux 그룹 아이콘 — SF Symbol 이름이면 그대로, 이모지면 글자 그대로. */
struct GroupIcon: View {
    let symbol: String?
    var color: Color = C.dim
    var size: CGFloat = 14
    var body: some View {
        if let s = symbol, UIImage(systemName: s) != nil {
            Image(systemName: s).font(.system(size: size * 0.85)).foregroundStyle(color).frame(width: size, height: size)
        } else if let s = symbol, s.range(of: #"^[\w.]+$"#, options: .regularExpression) == nil {
            Text(s).font(.system(size: size - 1))
        } else {
            Lic(name: "folder", color: color, size: size)
        }
    }
}

func hex(_ c: String?, _ fallback: Color = C.groupFallback) -> Color {
    guard var s = c?.trimmingCharacters(in: .whitespaces), s.hasPrefix("#") else { return fallback }
    s.removeFirst()
    guard let v = UInt64(s, radix: 16) else { return fallback }
    switch s.count {
    case 6: return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    case 8: return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255,
                         opacity: Double((v >> 24) & 0xFF) / 255)
    default: return fallback
    }
}

func ago(_ epoch: Double?) -> String {
    guard let epoch else { return "시각 모름" }
    let s = max(0, Int(Date().timeIntervalSince1970 - epoch))
    if s < 60 { return "\(s)초" }
    if s < 3600 { return "\(s / 60)분" }
    if s < 86400 { return "\(s / 3600)시간" }
    return "\(s / 86400)일"
}

func dur(_ start: Double?) -> String? {
    guard let start else { return nil }
    let el = Int(Date().timeIntervalSince1970 - start)
    if el >= 3600 { return "\(el / 3600)시간 \(el % 3600 / 60)분" }
    if el >= 60 { return "\(el / 60)분" }
    return "\(el)초"
}

func shortPath(_ p: String?) -> String {
    (p ?? "").replacingOccurrences(of: #"^/Users/[^/]+"#, with: "~", options: .regularExpression)
}

// MARK: - 글꼴(Pretendard, OFL) · 글자 배율

/** 대화 화면 글자 크기 — 읽는 영역(대화·시트·입력칸·셸 화면)만. «가» 버튼 · 두 손가락 핀치. */
final class TextScale: ObservableObject {
    static let shared = TextScale()
    static let MIN = 0.85, MAX = 1.6
    @Published var v: Double = {
        let x = UserDefaults.standard.double(forKey: "ui.textScale")
        return x == 0 ? 1 : min(max(x, MIN), MAX)
    }()
    @Published var pinching = false
    func set(_ x: Double) {
        v = (min(max(x, Self.MIN), Self.MAX) * 20).rounded() / 20
        UserDefaults.standard.set(v, forKey: "ui.textScale")
    }
    var pct: Int { Int((v * 100).rounded()) }
}

private struct ScaleKey: EnvironmentKey { static let defaultValue: Double = 1 }
extension EnvironmentValues {
    var textScale: Double {
        get { self[ScaleKey.self] }
        set { self[ScaleKey.self] = newValue }
    }
}

func pf(_ size: CGFloat, _ w: Font.Weight = .regular) -> Font {
    let name: String
    switch w {
    case .bold, .heavy, .black: name = "Pretendard-Bold"
    case .semibold: name = "Pretendard-SemiBold"
    case .medium: name = "Pretendard-Medium"
    default: name = "Pretendard-Regular"
    }
    return .custom(name, fixedSize: size)
}

func mono(_ size: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: size, weight: w, design: .monospaced) }

/** 읽는 영역 글자 — 환경의 배율을 곱한다. */
struct T: View {
    @Environment(\.textScale) private var k
    let s: String
    var size: CGFloat = 14.5
    var w: Font.Weight = .regular
    var color: Color = C.text
    var isMono = false
    var italic = false
    init(_ s: String, _ size: CGFloat = 14.5, _ w: Font.Weight = .regular, color: Color = C.text, mono: Bool = false, italic: Bool = false) {
        self.s = s; self.size = size; self.w = w; self.color = color; self.isMono = mono; self.italic = italic
    }
    var body: some View {
        let f = isMono ? mono(size * k, w) : pf(size * k, w)
        Text(s).font(italic ? f.italic() : f).foregroundStyle(color)
    }
}

/** 왼쪽 3px 띠(워크스페이스 색) + 1px 테두리 + 둥근 모서리 + 상태 물듦 — .bcard / .nav-card 공통. */
struct CardBG: ViewModifier {
    let wsc: Color, tint: Color, base: Color
    var radius: CGFloat = 10
    var outline: Color? = nil
    func body(content: Content) -> some View {
        content
            .background(alignment: .leading) {
                ZStack(alignment: .leading) { base; tint; wsc.frame(width: 3) }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(outline ?? C.border, lineWidth: 1))
    }
}

extension View {
    func card(_ wsc: Color, _ tint: Color, _ base: Color, radius: CGFloat = 10, outline: Color? = nil) -> some View {
        modifier(CardBG(wsc: wsc, tint: tint, base: base, radius: radius, outline: outline))
    }
    func pill(_ bg: Color, _ line: Color? = nil, r: CGFloat = 8) -> some View {
        self.background(bg, in: RoundedRectangle(cornerRadius: r))
            .overlay(RoundedRectangle(cornerRadius: r).stroke(line ?? .clear, lineWidth: 1))
    }
}

struct Dot: View {
    let color: Color
    var hollow = false
    var body: some View {
        if hollow { Circle().stroke(color, lineWidth: 1.5).frame(width: 8, height: 8) }
        else { Circle().fill(color).frame(width: 8, height: 8) }
    }
}

/** 모노 태그 — «tab:1193» · 워크스페이스 제목. on 이면 에메랄드. */
struct Tag: View {
    let text: String
    var on = false
    var body: some View {
        Text(text).font(mono(11)).foregroundStyle(on ? C.accent : C.dim).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(on ? C.accentTint : C.bg, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? C.accent.opacity(0.35) : C.border, lineWidth: 1))
    }
}

struct Chip: View {
    let text: String
    var color: Color = C.dim
    var bg: Color = C.panel2
    var body: some View {
        Text(text).font(pf(12, .medium)).foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 2)
            .background(bg, in: RoundedRectangle(cornerRadius: 6))
    }
}

/** 작은 원형 게이지. */
struct Ring: View {
    let pct: Int
    var size: CGFloat = 14
    var color: Color? = nil
    var body: some View {
        let c = color ?? (pct >= 80 ? C.red : pct >= 60 ? C.amber : C.green)
        ZStack {
            Circle().stroke(C.border, lineWidth: 2.5)
            Circle().trim(from: 0, to: CGFloat(min(max(pct, 0), 100)) / 100)
                .stroke(c, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
        }.frame(width: size - 2.5, height: size - 2.5).frame(width: size, height: size)
    }
}

let CTX_WARN = 80

struct CtxBadge: View {
    let c: Ctx
    var body: some View {
        let tok: String? = c.used.map { $0 >= 1_000_000 ? String(format: "%.1fM", Double($0) / 1e6) : "\($0 / 1000)k" }
        HStack(spacing: 4) {
            if let p = c.pct {
                Ring(pct: p, size: 13)
                Text("\(p)%").font(pf(11)).foregroundStyle(p >= CTX_WARN ? C.amberText : C.dim)
            } else if let tok { Text(tok).font(pf(11)).foregroundStyle(C.dim) }
        }.opacity(c.source == "statusline" ? 1 : 0.8)
    }
}

struct Divider1: View { var body: some View { C.border.frame(height: 1) } }
