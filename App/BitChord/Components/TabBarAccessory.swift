import SwiftUI

/// Shared glass backing for the native accessory and the pre-iOS 26 floating controls.
struct LiquidGlassSurface<Shape: InsettableShape>: View {
    let shape: Shape
    var namespace: Namespace.ID? = nil
    var identifier: String? = nil
    var interactive = false
    var reduceBlur = false

    @ViewBuilder
    var body: some View {
        if #available(iOS 26.0, *) {
            if interactive {
                matched(shape.fill(Color.clear)
                    .glassEffect(.regular.tint(Color.black.opacity(0.18)).interactive(), in: shape))
            } else {
                matched(shape.fill(Color.clear)
                    .glassEffect(.regular.tint(Color.black.opacity(0.18)), in: shape))
            }
        } else if reduceBlur {
            matched(shape.fill(Color.black.opacity(0.82))
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.25), .white.opacity(0.08)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                })
        } else {
            matched(shape.fill(.ultraThinMaterial)
                .overlay { shape.fill(Color.black.opacity(0.18)) }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.25), .white.opacity(0.08)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                })
        }
    }

    @ViewBuilder
    private func matched<Content: View>(_ content: Content) -> some View {
        if let namespace, let identifier {
            content.matchedGeometryEffect(id: identifier, in: namespace)
        } else {
            content
        }
    }
}

/// The iOS 26 bottom accessory adapts its control density to the system's tab-bar placement.
@available(iOS 26.0, *)
struct NativeMiniPlayerAccessory: View {
    let tab: AppTab

    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        let covered = router.sheet != nil
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                if !covered, let notice = player.notice {
                    QueueNoticeView(notice: notice)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: notice.id) {
                            try? await Task.sleep(for: .seconds(2.5))
                            guard !Task.isCancelled, player.notice?.id == notice.id else { return }
                            withAnimation(.easeOut(duration: 0.25)) { player.notice = nil }
                        }
                }
                if !covered, player.currentSong != nil {
                    MiniPlayer(tab: tab, isCompact: placement == .inline)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, AppTheme.gutter)
            .frame(maxWidth: AppTheme.floatingBarMaxWidth)
        }
        .opacity(covered ? 0 : 1)
        .allowsHitTesting(!covered)
        .accessibilityHidden(covered)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: placement == .inline)
        .animation(.spring(duration: 0.3), value: player.notice?.id)
        .animation(.spring(duration: 0.3), value: player.currentSong == nil)
    }
}

/// The custom floating controls used before iOS 26, with shared-element transitions between
/// the expanded two-capsule layout and the minimized three-element row.
struct FallbackTabBarAccessory: View {
    let selectedTab: AppTab
    let lastMainTab: AppTab
    let isMinimized: Bool
    let selectTab: (AppTab) -> Void
    let expand: () -> Void

    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Namespace private var namespace

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: 8) { accessory }
            } else {
                accessory
            }
        }
        .padding(.horizontal, AppTheme.gutter)
        .padding(.bottom, 8)
        .frame(maxWidth: AppTheme.floatingBarMaxWidth)
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: isMinimized)
        .animation(.spring(duration: 0.3), value: player.notice?.id)
        .animation(.spring(duration: 0.3), value: player.currentSong == nil)
        .opacity(router.sheet == nil ? 1 : 0)
        .allowsHitTesting(router.sheet == nil)
        .accessibilityHidden(router.sheet != nil)
    }

    @ViewBuilder
    private var accessory: some View {
        VStack(spacing: 8) {
            if let notice = player.notice {
                QueueNoticeView(notice: notice)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: notice.id) {
                        try? await Task.sleep(for: .seconds(2.5))
                        guard !Task.isCancelled, player.notice?.id == notice.id else { return }
                        withAnimation(.easeOut(duration: 0.25)) { player.notice = nil }
                    }
            }
            if isMinimized {
                minimizedRow
                    .transition(.opacity)
            } else {
                expandedLayout
                    .transition(.opacity)
            }
        }
    }

    private var expandedLayout: some View {
        VStack(spacing: 8) {
            if player.currentSong != nil {
                MiniPlayer(tab: selectedTab, matchedNamespace: namespace)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            expandedTabs
        }
    }

    private var minimizedRow: some View {
        HStack(spacing: 8) {
            let activeMainTab = selectedTab == .search ? lastMainTab : selectedTab
            Button(action: expand) {
                Image(systemName: activeMainTab.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background {
                        LiquidGlassSurface(shape: Circle(), namespace: namespace, identifier: "tab-bar", interactive: true)
                    }
                    .overlay {
                        if selectedTab == activeMainTab {
                            Circle()
                                .fill(AppTheme.accentRed.opacity(0.34))
                                .matchedGeometryEffect(id: "active-tab", in: namespace)
                                .padding(2)
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show \(activeMainTab.title) tab controls")
            .accessibilityIdentifier(activeMainTab.accessibilityID)

            if player.currentSong != nil {
                MiniPlayer(tab: selectedTab, isCompact: true, matchedNamespace: namespace)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
            }

            searchButton(isCollapsed: true)
        }
    }

    private var expandedTabs: some View {
        HStack(spacing: 3) {
            ForEach(AppTab.allCases) { tab in
                Button { selectTab(tab) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 18, weight: selectedTab == tab ? .semibold : .regular))
                            .frame(height: 20)
                        Text(tab.title)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(.white.opacity(selectedTab == tab ? 1 : 0.82))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background {
                        if selectedTab == tab {
                            Capsule(style: .continuous)
                                .fill(AppTheme.accentRed.opacity(0.34))
                                .matchedGeometryEffect(id: "active-tab", in: namespace)
                                .padding(2)
                        }
                        if tab == .search {
                            Capsule(style: .continuous)
                                .fill(Color.clear)
                                .matchedGeometryEffect(id: "search-tab", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityIdentifier(tab.accessibilityID)
            }
        }
        .padding(5)
        .background {
            LiquidGlassSurface(shape: Capsule(style: .continuous), namespace: namespace, identifier: "tab-bar")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tabBar.fallback")
    }

    @ViewBuilder
    private func searchButton(isCollapsed: Bool) -> some View {
        Button { selectTab(.search) } label: {
            Image(systemName: AppTab.search.symbol)
                .font(.system(size: 18, weight: selectedTab == .search ? .semibold : .regular))
                .foregroundStyle(.white)
                .frame(width: isCollapsed ? 48 : nil, height: isCollapsed ? 48 : 20)
                .frame(maxWidth: isCollapsed ? nil : .infinity)
                .background {
                    if isCollapsed {
                        LiquidGlassSurface(shape: Circle(), namespace: namespace, identifier: "search-tab", interactive: true)
                    }
                    if selectedTab == .search {
                        (isCollapsed ? AnyShape(Circle()) : AnyShape(Capsule(style: .continuous)))
                            .fill(AppTheme.accentRed.opacity(0.34))
                            .matchedGeometryEffect(id: "active-tab", in: namespace)
                            .padding(2)
                    }
                }
                .contentShape(isCollapsed ? AnyShape(Circle()) : AnyShape(Capsule(style: .continuous)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppTab.search.title)
        .accessibilityIdentifier(AppTab.search.accessibilityID)
    }
}
