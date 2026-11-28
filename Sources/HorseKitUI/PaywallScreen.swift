import SwiftUI
import StoreKit
import HorseKitCore

/// One paywall drawn from its design: the background behind everything, the content scrolling
/// above a footer pinned to the bottom, the close button on top — the same layout the dashboard's
/// preview draws, so what the designer sees is what ships.
struct PaywallScreen: View {
    @ObservedObject var model: PaywallModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.paywallFollowsDeviceAppearance) private var followsDevice
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var design: PaywallDesign { model.design }
    private var layout: PaywallDesign.Layout { design.layout }

    var body: some View {
        GeometryReader { geo in
            let safe = geo.safeAreaInsets
            let content = design.content.filter(model.shows)
            let footer = design.footer.filter(model.shows)
            let firstBleeds = content.first.map(Self.bleedsTop) ?? false
            ZStack(alignment: .top) {
                if isSplit(geo.size) {
                    // The background fills one half, the page the other over the theme's own
                    // background: a column centred on a wide window left most of it empty.
                    // The halves are laid out edge to edge, safe areas and all, and the page
                    // goes over its half: each half ignoring the safe area on its own left a
                    // strip between them on a Mac window.
                    GeometryReader { full in
                        HStack(spacing: 0) {
                            PaywallBackground(background: design.background, theme: model.theme)
                                .environment(\.paywallIsSplit, true)
                                .frame(width: full.size.width / 2, height: full.size.height)
                                .clipped()
                            model.theme.background
                                .frame(width: full.size.width / 2, height: full.size.height)
                        }
                    }
                    .ignoresSafeArea()
                    HStack(spacing: 0) {
                        Color.clear.frame(width: geo.size.width / 2)
                        page(content: content, footer: footer, firstBleeds: firstBleeds, safe: safe, split: true)
                    }
                } else {
                    PaywallBackground(background: design.background, theme: model.theme).ignoresSafeArea()
                    page(content: content, footer: footer, firstBleeds: firstBleeds, safe: safe)
                }
                closeButton.padding(.top, 2)
            }
        }
        .foregroundColor(model.theme.text)
        .preferredColorScheme(followsDevice ? nil : model.theme.colorScheme)
        .overlay(confetti)
        .overlay(gate)
        .alert(item: $model.alert) { a in
            Alert(title: Text(a.title), message: a.message.isEmpty ? nil : Text(a.message), dismissButton: .default(Text(model.messages.ok)))
        }
        .modifier(StoreSheets(model: model))
        .onAppear { model.reduceMotion = reduceMotion }
        .task { await model.revealClose(after: design.close.delaySeconds) }
    }

    /// Side by side: the design asks for it and the screen is a wide one, regular width and
    /// wider than tall (an iPad on its side, a Mac window). An iPad upright keeps the column.
    private func isSplit(_ size: CGSize) -> Bool {
        layout.wide == .split && horizontalSizeClass == .regular && size.width > size.height
    }

    /// The content scrolling above the footer pinned to the bottom.
    private func page(content: [PaywallBlock], footer: [PaywallBlock], firstBleeds: Bool, safe: EdgeInsets,
                      split: Bool = false) -> some View {
        VStack(spacing: 0) {
            scroll(content, top: firstBleeds ? 0 : safe.top, statusBar: safe.top, split: split)
            if !footer.isEmpty {
                VStack(spacing: min(CGFloat(layout.spacing), 12)) {
                    ForEach(footer) { block(for: $0, first: false, statusBar: 0) }
                }
                .padding(.top, layout.footerBackground == nil ? 10 : 14)
                .padding(.bottom, max(safe.bottom, 12))
                .frame(maxWidth: CGFloat(layout.maxWidth))
                .frame(maxWidth: .infinity)
                // Its own backdrop, edge to edge and under the home indicator, with a hairline on top.
                .background(footerBackdrop)
            }
        }
        .ignoresSafeArea(edges: .vertical)
    }

    @ViewBuilder private var footerBackdrop: some View {
        if let bg = layout.footerBackground {
            model.theme.color(bg, "surface")
                .overlay(dividerLine, alignment: .top)
        } else {
            dividerLine.frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder private var dividerLine: some View {
        if layout.footerDivider { model.theme.color("border", "#E2E2E8").frame(height: 1 / displayScale).opacity(0.9) }
    }

    static func isFlexibleSpacer(_ b: PaywallBlock) -> Bool {
        if case .spacer(let s) = b.kind { return s.flexible }
        return false
    }

    static func isFullBleed(_ b: PaywallBlock) -> Bool {
        if case .media(let m) = b.kind { return m.fullBleed }
        return false
    }

    /// Full-bleed media and custom views span the screen on an iPad.
    static func spansScreen(_ b: PaywallBlock) -> Bool {
        if case .custom(let c) = b.kind { return c.fullBleed }
        return isFullBleed(b)
    }

    /// Either of them also runs under the status bar when it comes first — an app's own header
    /// view starts at the top of the screen, just as a hero image does.
    static func bleedsTop(_ b: PaywallBlock) -> Bool { spansScreen(b) }

    /// The content scrolls; when it is shorter than the room it has, it fills it, so a flexible
    /// spacer can push the rest down. Its bottom edge fades out over the last 18 points.
    ///
    /// Split, beside the background: a flexible spacer is there to make room for the picture
    /// behind the page, and the picture isn't behind it any more, so spacers close and the
    /// content sits in the middle of its half.
    private func scroll(_ blocks: [PaywallBlock], top: CGFloat, statusBar: CGFloat, split: Bool = false) -> some View {
        GeometryReader { viewport in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: CGFloat(layout.spacing)) {
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { i, b in
                        if !(split && Self.isFlexibleSpacer(b)) {
                            block(for: b, first: i == 0, statusBar: statusBar)
                        }
                    }
                }
                .padding(.top, top)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: split ? .center : .top)
            }
            .mask(VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
            })
        }
    }

    @ViewBuilder private func block(for b: PaywallBlock, first: Bool, statusBar: CGFloat) -> some View {
        let pad = CGFloat(layout.padding)
        Group {
            switch b.kind {
            case .text(let t): TextBlockView(block: t, model: model).padding(.horizontal, pad)
            case .media(let m): MediaBlockView(block: m, model: model, extraTop: first && m.fullBleed ? statusBar : 0).padding(.horizontal, m.fullBleed ? 0 : pad)
            case .features(let f): FeaturesBlockView(block: f, model: model).padding(.horizontal, pad)
            case .plans(let p): PlansBlockView(block: p, model: model).padding(.horizontal, pad)
            case .trialToggle(let t): TrialToggleView(block: t, model: model).padding(.horizontal, pad)
            case .cta(let c): CTAButtonView(block: c, model: model).padding(.horizontal, pad)
            case .legal(let l): LegalBlockView(block: l, model: model).padding(.horizontal, pad)
            case .reviews(let r): ReviewsBlockView(block: r, model: model).padding(.horizontal, pad)
            case .carousel(let c): CarouselBlockView(block: c, model: model).padding(.horizontal, pad)
            case .comparison(let c): ComparisonBlockView(block: c, model: model).padding(.horizontal, pad)
            case .banner(let banner): BannerBlockView(block: banner, blockId: b.id, model: model).padding(.horizontal, pad)
            case .spacer(let s):
                if s.flexible { SwiftUI.Spacer(minLength: 0) } else { Color.clear.frame(height: CGFloat(s.height)) }
            case .custom(let c): CustomBlockView(block: c, extraTop: first && c.fullBleed ? statusBar : 0).padding(.horizontal, c.fullBleed ? 0 : pad)
            }
        }
        .padding(.top, CGFloat(b.marginTop))
        // The column is `maxWidth` wide on an iPad or a Mac; full-bleed media spans the screen.
        .frame(maxWidth: Self.spansScreen(b) ? .infinity : CGFloat(layout.maxWidth))
        .frame(maxWidth: .infinity)
    }

    // MARK: Close

    @ViewBuilder private var closeButton: some View {
        let close = design.close
        if close.show {
            let color = model.theme.color(close.color, "text")
            HStack {
                if close.position == .trailing { SwiftUI.Spacer() }
                Button { model.onClose() } label: {
                    Group {
                        if close.style == .text {
                            Text(model.text(close.label).isEmpty ? model.messages.close : model.text(close.label)).font(.system(size: 15))
                        } else {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(model.theme.text.opacity(0.12)))
                        }
                    }
                    .foregroundColor(color)
                    .frame(minWidth: 44, minHeight: 44, alignment: close.position == .leading ? .leading : .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.messages.close)
                if close.position == .leading { SwiftUI.Spacer() }
            }
            // In line with the content's side padding, as an app's own paywall puts it; the ✕'s
            // circle sits 7 pt inside its 44 pt tap area.
            .padding(.horizontal, max(CGFloat(layout.padding) - (close.style == .text ? 0 : 7), 9))
            .opacity(model.closeVisible ? close.opacity : 0)
            .allowsHitTesting(model.closeVisible)
        }
    }

    @ViewBuilder private var confetti: some View {
        if model.celebrating {
            let t = model.theme
            ConfettiView(colors: [t.accent, t.color("badge", "accent"), .yellow, .pink, .mint, .orange]).ignoresSafeArea()
        }
    }

    @ViewBuilder private var gate: some View {
        if let action = model.gate {
            ParentalGateView(messages: model.messages, accent: model.theme.accent, onPass: { model.run(action) }, onCancel: { model.gate = nil })
                .transition(.opacity)
        }
    }
}

/// The App Store's own sheets: manage a subscription, redeem an offer code — where the platform
/// has them. Elsewhere "Manage" opens the subscriptions page on the web.
private struct StoreSheets: ViewModifier {
    @ObservedObject var model: PaywallModel

    func body(content: Content) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 16.0, *) {
            content
                .manageSubscriptionsSheet(isPresented: $model.showManage)
                .offerCodeRedemption(isPresented: $model.showRedeem) { _ in }
        } else {
            content.manageSubscriptionsSheet(isPresented: $model.showManage)
        }
        #else
        content
        #endif
    }
}
