// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

private enum AgentPage: Equatable { case sessions, limits, usage }

private struct AgentOverviewHeightKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Session-first overview, with limits and history one level away.
struct NotchAgentsView: View {
    let size: CGSize
    @ObservedObject private var monitor = AgentMonitor.shared
    @ObservedObject private var approvals = ApprovalCenter.shared
    @ObservedObject private var usage = AgentUsageService.shared
    @ObservedObject private var accounts = CodexProfileLimitsService.shared
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.notchSettingsPreview) private var preview
    @State private var selectedSession: Int32?
    @State private var page: AgentPage = .sessions
    @State private var overviewHeight: CGFloat?
    @AppStorage(DefaultsKey.notchAgentsPeriod) private var period = AgentPeriod.today.rawValue
    @AppStorage(DefaultsKey.notchAgentsLimitDisplay) private var display = NotchAgentLimitDisplay.remaining.rawValue
    @AppStorage(DefaultsKey.notchAgentsCardOrder) private var cardOrder = ""
    @AppStorage(DefaultsKey.notchAgentsHiddenCards) private var hiddenCards = ""
    @AppStorage(DefaultsKey.notchAgentsClaude) private var claude = true
    @AppStorage(DefaultsKey.notchAgentsCodex) private var codex = true
    @AppStorage(DefaultsKey.notchAgentsOpenCode) private var opencode = true
    @AppStorage(DefaultsKey.notchAgentsCopilot) private var copilot = true
    @AppStorage(DefaultsKey.notchAgentsCursor) private var cursor = true

    private var text: NotchAgentStrings { FeatureStrings.notchAgents(l10n.language) }
    private var chosenPeriod: AgentPeriod { AgentPeriod(rawValue: period) ?? .today }
    private func label(_ key: NotchAgentPanelText) -> String { NotchAgentStrings.panel(key, language: l10n.language) }
    private var codexAccounts: [CodexProfileLimitsState] {
        _ = (codex, hiddenCards)
        return codex && (cards.contains(.limits) || cards.contains(.resets)) ? accounts.states : []
    }
    private var providers: [AgentProvider] {
        _ = (claude, codex, opencode, copilot, cursor)
        return NotchAgentSupport.pageProviders(snapshot: usage.snapshot, hasCodexAccounts: !codexAccounts.isEmpty,
                                               hasClaudeAccount: !usage.claudeProfile.isDefault)
    }
    private var cards: [NotchAgentCard] { _ = (cardOrder, hiddenCards); return NotchAgentSupport.cards() }
    private var interactiveSessions: [AgentSession] {
        guard cards.contains(.live) else { return [] }
        return AgentSession.ordered(monitor.agents, approvals: Set(approvals.pending.keys),
                                    questions: Set(approvals.questions.keys))
    }
    private var legacyProviders: [AgentProvider] { providers.filter { NotchAgentSupport.legacyLive.contains($0) } }
    private var limitTiles: [NotchAgentTile] {
        let visible = providers.filter { cards.contains(.limits) || ($0 == .codex && cards.contains(.resets)) }
        return NotchAgentSupport.tiles(cards: [.limits], providers: visible, codexAccounts: codexAccounts.map(\.id),
                                       claudeAccount: usage.claudeProfile.isDefault ? nil : usage.claudeProfile.id)
    }
    private var usageRows: [[NotchAgentTile]] {
        NotchAgentSupport.rows(NotchAgentSupport.tiles(cards: cards.filter { ![.limits, .live, .resets].contains($0) }, providers: providers), width: size.width)
    }
    private var hasLayer: Bool { page != .sessions || selectedSession != nil }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            Group {
                if let id = selectedSession, let agent = monitor.agents.first(where: { $0.id == id }) {
                    NotchInteractiveSessionDetail(agent: agent) { selectedSession = nil }.id(id)
                } else if page != .sessions {
                    panel(now: context.date)
                } else {
                    overview(now: context.date)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .environment(\.locale, l10n.language.formattingLocale())
        .onAppear {
            usage.pageDidAppear(preview: preview); accounts.pageDidAppear(preview: preview)
            syncPresentation()
        }
        .onReceive(approvals.approvalRequested) { _ in
            guard !preview else { return }
            selectedSession = nil
            page = .sessions
        }
        .onChange(of: page) { _, _ in syncPresentation() }
        .onChange(of: selectedSession) { _, _ in syncPresentation() }
        .onChange(of: monitor.agents.map(\.id)) { _, ids in
            if let selectedSession, !ids.contains(selectedSession) { self.selectedSession = nil }
        }
        .onDisappear {
            guard !preview else { return }
            NotchService.shared.setPageLayer(.agents, close: nil)
            usage.pageDidDisappear(); accounts.pageDidDisappear()
        }
    }

    private func syncPresentation() {
        guard !preview else { return }
        NotchService.shared.setAgentsPresentation(overviewHeight: overviewHeight, close: hasLayer ? {
            selectedSession = nil; page = .sessions
        } : nil)
    }

    private func overview(now: Date) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        if interactiveSessions.isEmpty {
                            Text(label(.noSessions)).font(.system(size: 11)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity).padding(.vertical, 20)
                        }
                        ForEach(interactiveSessions) { agent in
                            NotchInteractiveSessionCard(agent: agent) { selectedSession = agent.id }.id(agent.id)
                        }
                        if cards.contains(.live), !legacyProviders.isEmpty {
                            NotchAgentLiveCard(snapshot: usage.snapshot, providers: legacyProviders, text: text)
                                .frame(height: NotchAgentSupport.cardHeight)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 6)
                    .background(GeometryReader { geometry in Color.clear.preference(key: AgentOverviewHeightKey.self, value: ["sessions": geometry.size.height]) })
                }
                .padding(.horizontal, -6)
                .onReceive(approvals.approvalRequested) { pid in scroll.scrollTo(pid, anchor: .top) }
                .onChange(of: interactiveSessions.map(\.id)) { _, _ in
                    if let first = interactiveSessions.first, approvals.pending[first.id] != nil {
                        scroll.scrollTo(first.id, anchor: .top)
                    }
                }
                .onAppear {
                    if let first = interactiveSessions.first, approvals.pending[first.id] != nil {
                        scroll.scrollTo(first.id, anchor: .top)
                    }
                }
            }
            footer(now: now)
                .background(GeometryReader { geometry in Color.clear.preference(key: AgentOverviewHeightKey.self, value: ["footer": geometry.size.height]) })
        }
        .padding(.horizontal, 3)
        .onPreferenceChange(AgentOverviewHeightKey.self) { heights in
            guard let list = heights["sessions"], let footer = heights["footer"] else { return }
            let height = list + footer
            if abs((overviewHeight ?? -1) - height) > 0.5 { overviewHeight = height; syncPresentation() }
        }
    }

    private func footer(now: Date) -> some View {
        HStack(spacing: 16) {
            ForEach([AgentProvider.claude, .codex].filter { providers.contains($0) && cards.contains(.limits) }) { provider in
                summary(provider, now: now)
            }
            Spacer(minLength: 4)
            Button { page = .limits } label: { Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 14)).frame(width: 26, height: 24) }
                .buttonStyle(.plain).help(label(.limitsAndUsage)).accessibilityLabel(label(.limitsAndUsage))
        }
        .font(.system(size: 10)).padding(.top, 6)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
    }

    private func summary(_ provider: AgentProvider, now: Date) -> some View {
        let readings: [NotchAgentAccountLimits] = provider == .codex && !codexAccounts.isEmpty
            ? codexAccounts.map { .init(name: $0.profile.name, limits: $0.currentLimits(at: now)) }
            : [.init(name: provider.displayName, limits: usage.snapshot.limits[provider])]
        let selected = NotchAgentSupport.sessionSummary(readings, now: now)
        return HStack(spacing: 5) {
            NotchAgentMark(provider: provider, size: 9).frame(width: 13, height: 13)
            if let selected {
                let window = selected.window
                Text(display == NotchAgentLimitDisplay.used.rawValue ? text.usedShare(AgentFormat.percent(window.usedFraction)) : text.left(AgentFormat.percent(window.remainingFraction)))
                    .foregroundStyle(agentLimitTint(provider, usedFraction: window.usedFraction))
                if let reset = AgentLimitSupport.displayedReset(window, now: now) {
                    Label((window.estimatedResetsAt == nil ? "" : "≈ ") + AgentFormat.duration(max(60, reset.timeIntervalSince(now)), locale: l10n.language.formattingLocale()), systemImage: "arrow.clockwise")
                        .labelStyle(NotchAgentInlineLabel()).foregroundStyle(.secondary)
                }

            } else { Text("—").foregroundStyle(.secondary) }
        }
        .lineLimit(1).minimumScaleFactor(0.8).monospacedDigit()
        .opacity(selected.map { NotchAgentSupport.limitsAreStale($0.limits, provider: provider, account: provider == .codex && !codexAccounts.isEmpty, now: now) ? 0.6 : 1 } ?? 1)
        .help(provider.displayName + (selected.map { " · " + $0.name + " · " + text.updated($0.limits.observedAt.formatted(.relative(presentation: .named).locale(l10n.language.formattingLocale()))) } ?? ""))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(provider.displayName + (selected.map { " · " + $0.name } ?? ""))
        .accessibilityValue(selected.map { display == NotchAgentLimitDisplay.used.rawValue ? text.usedShare(AgentFormat.percent($0.window.usedFraction)) : text.left(AgentFormat.percent($0.window.remainingFraction)) } ?? text.waitingForLimits)
    }

    private func panel(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                NotchAgentBackButton(action: { page = .sessions }, label: label(.back))
                Text(label(.limitsAndUsage)).font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 0)
                periodMenu
                    .opacity(page == .usage ? 1 : 0)
                    .allowsHitTesting(page == .usage)
                    .accessibilityHidden(page != .usage)
            }
            .frame(height: 28)
            HStack(spacing: 2) {
                panelTab(text.limitsCard, page: .limits)
                panelTab(label(.usageAndHistory), page: .usage)
            }
            .padding(3)
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            ScrollView {
                if page == .limits {
                    VStack(spacing: 8) {
                        ForEach(limitTiles) { tile in
                            if let provider = tile.provider {
                                VStack(alignment: .leading, spacing: 0) {
                                    NotchAgentLimitsCard(provider: provider, snapshot: usage.snapshot, now: now,
                                        display: NotchAgentLimitDisplay(rawValue: display) ?? .remaining, text: text,
                                        account: account(tile, now: now), showsLimits: cards.contains(.limits),
                                        accountName: provider == .claude ? claudeAccountName : nil)
                                    if provider == .codex, cards.contains(.resets) {
                                        if let id = tile.accountID {
                                            if let state = codexAccounts.first(where: { $0.id == id }) {
                                                NotchAgentResetsCard(now: now, text: text, profile: state.profile)
                                                    .id(state.profile.directory)
                                            }
                                        } else {
                                            NotchAgentResetsCard(now: now, text: text)
                                        }
                                    }
                                }
                            }
                        }
                        if limitTiles.isEmpty && !(providers.contains(.codex) && cards.contains(.resets)) { Text(text.noCards).foregroundStyle(.secondary).font(.system(size: 11)).padding(.vertical, 16) }
                    }
                } else {
                    grid(usageRows, now: now)
                }
            }
            .contentMargins(.trailing, 12, for: .scrollContent)
        }.padding(.horizontal, 3)
    }

    private func panelTab(_ title: String, page target: AgentPage) -> some View {
        Button { page = target } label: {
            Text(title).font(.system(size: 10)).foregroundStyle(page == target ? .primary : .secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(.white.opacity(page == target ? 0.10 : 0),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 6, lifts: false))
        .accessibilityAddTraits(page == target ? .isSelected : [])
    }

    private var periodMenu: some View {
        NotchMenuButton(title: text.period(chosenPeriod), items: AgentPeriod.allCases.map { option in
            NotchMenuItem(title: text.period(option), checked: option == chosenPeriod) { period = option.rawValue }
        }, cornerRadius: 9) { NotchBandMenuLabel(title: text.period(chosenPeriod)) }
    }

    private func grid(_ rows: [[NotchAgentTile]], now: Date) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(spacing: 12) { ForEach(row) { tile in card(tile, now: now) } }
                    .frame(height: NotchAgentSupport.height(of: row))
            }
        }
    }

    @ViewBuilder private func card(_ tile: NotchAgentTile, now: Date) -> some View {
        let snapshot = usage.snapshot
        switch tile.card {
        case .spend: NotchAgentSpendCard(snapshot: snapshot, providers: providers, period: chosenPeriod, text: text)
        case .trend: NotchAgentTrendCard(snapshot: snapshot, providers: providers, period: chosenPeriod, text: text)
        case .models, .projects:
            NotchAgentShareCard(title: text.card(tile.card), symbol: tile.card.symbol,
                shares: tile.card == .models ? snapshot.usage(chosenPeriod).models : snapshot.usage(chosenPeriod).projects,
                byCost: snapshot.usage(chosenPeriod).fullyPriced, text: text)
        case .activity: NotchAgentActivityCard(snapshot: snapshot, text: text)
        case .limits, .live, .resets: EmptyView()
        }
    }
    private func account(_ tile: NotchAgentTile, now: Date) -> NotchAgentAccount? {
        if tile.provider == .claude, tile.accountID != nil {
            let strings = FeatureStrings.codexAccounts(l10n.language)
            return NotchAgentAccount(name: claudeAccountName, limits: usage.snapshot.limits[.claude],
                plan: usage.snapshot.plans[.claude]?.name, checking: usage.claudeAccountChecking,
                failure: usage.claudeAccountFailure.map(text.claudeCode), refreshHint: strings.refreshHint,
                checkLabel: strings.check, refresh: usage.checkClaudeAccount)
        }
        guard let id = tile.accountID, let state = codexAccounts.first(where: { $0.id == id }) else { return nil }
        let strings = FeatureStrings.codexAccounts(l10n.language)
        let failure = state.failure.map { failure -> String in
            switch failure {
            case .missingCLI: return text.resetsNeedCodex
            case .invalidProfile: return strings.folderProblem
            case .needsSignIn: return strings.signIn
            case .outdated: return strings.update
            case .unavailable, .cancelled: return strings.failed
            }
        }
        return NotchAgentAccount(name: state.profile.name, limits: state.currentLimits(at: now), plan: state.plan,
                                 checking: state.checking, failure: failure, refreshHint: strings.refreshHint,
                                 checkLabel: strings.check) { accounts.refresh(id: id, force: true) }
    }

    private var claudeAccountName: String {
        let name = usage.claudeProfile.name(defaultName: FeatureStrings.claudeAccount(l10n.language).defaultAccount)
        guard let email = usage.claudeAccountIdentity?.email else { return name }
        return usage.claudeProfile.isDefault ? email : name + " · " + email
    }
}

private struct NotchAgentChip: View {
    let text: String
    var tint: Color = .white

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(tint.opacity(0.9))
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(tint.opacity(0.14), in: Capsule(style: .continuous))
    }
}

// MARK: Limits

/// The share keeps its meaning at every width. A reset countdown uses spare
/// room, otherwise its full date remains in the row's tooltip.
private struct NotchAgentLimitReading: View {
    let title: String
    let share: String
    let countdown: String?
    let tint: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                heading.fixedSize()
                if let countdown {
                    Label(countdown, systemImage: "arrow.clockwise")
                        .labelStyle(NotchAgentInlineLabel())
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .accessibilityIdentifier("notch.agentLimitCountdown")
                }
                Spacer(minLength: 2)
                reading
            }
            HStack(spacing: 5) {
                heading.minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                reading
            }
        }
    }

    private var heading: some View {
        Text(title)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(1)
    }

    private var reading: some View {
        Text(share)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(tint)
            .fixedSize()
            .contentTransition(.numericText())
            .accessibilityIdentifier("notch.agentLimitShare")
    }
}

/// An explicitly chosen account's card: only its own checks, never the reading the
/// logs give the provider's other account, even when its check failed.
private struct NotchAgentAccount {
    let name: String
    let limits: AgentLimits?
    let plan: String?
    let checking: Bool
    let failure: String?
    let refreshHint: String
    let checkLabel: String
    let refresh: () -> Void
}

private struct NotchAgentLimitsCard: View {
    let provider: AgentProvider
    let snapshot: AgentUsageSnapshot
    let now: Date
    let display: NotchAgentLimitDisplay
    let text: NotchAgentStrings
    var account: NotchAgentAccount? = nil
    var showsLimits = true
    var accountName: String? = nil
    @Environment(\.locale) private var locale

    private var limits: AgentLimits? {
        guard let account else { return snapshot.limits[provider] }
        return account.limits
    }

    /// A reading from a while ago: still the latest known, shown quieter
    /// until it is checked again.
    private var stale: Bool {
        NotchAgentSupport.limitsAreStale(limits, provider: provider, account: account != nil, now: now)
    }

    /// Two rows fit: the session and whichever longer window binds first.
    private var windows: [AgentLimitWindow] {
        let all = (limits?.windows ?? []).map { AgentLimitSupport.current($0, at: now) }
        let session = all.first { $0.kind == .session }
        let longer = all.filter { $0.kind != .session }.max { $0.usedPercent < $1.usedPercent }
        return [session, longer].compactMap { $0 }
    }

    var body: some View {
        let windows = windows
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 6) {
                NotchAgentCardHeader(title: account?.name ?? accountName ?? snapshot.plans[provider]?.name ?? "",
                                     symbol: provider.symbol, tint: provider.tint, provider: provider) {
                    HStack(spacing: 4) {
                        if let account {
                            if let plan = account.plan { NotchAgentChip(text: plan, tint: provider.tint) }
                            // A check waiting its turn shows as one under way.
                            if account.checking {
                                ProgressView().controlSize(.mini).scaleEffect(0.65).frame(width: 12, height: 12)
                            } else {
                                Button(action: account.refresh) {
                                    Image(systemName: "arrow.clockwise").font(.system(size: 10))
                                }
                                .buttonStyle(.plain)
                                .help(account.checkLabel)
                                .accessibilityLabel(account.checkLabel)
                            }
                        } else {
                            if !snapshot.working(provider).isEmpty { NotchAgentPulse(tint: provider.tint, size: 5) }
                        }
                    }
                }
                .help(account?.name ?? accountName ?? provider.displayName)
                if showsLimits {
                    if let account {
                        let notes = NotchAgentSupport.accountNotes(
                            hasWindows: !windows.isEmpty, checking: account.checking, failure: account.failure,
                            hint: account.refreshHint, loading: text.loading,
                            updated: limits.map { text.updated($0.observedAt.formatted(
                                .relative(presentation: .named, unitsStyle: .abbreviated).locale(locale))) })
                        if let placeholder = notes.placeholder {
                            Text(placeholder).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                        }
                        if !windows.isEmpty { meters(windows) }
                        // What went wrong since the reading shown, or how old it is.
                        if let note = notes.caption {
                            Text(note)
                                .font(.system(size: 8.5))
                                .foregroundStyle(account.failure == nil && !stale ? Color.secondary : Color.orange)
                                .lineLimit(1)
                        }
                    } else if windows.isEmpty {
                        estimate
                    } else {
                        meters(windows)
                        caption
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func meters(_ windows: [AgentLimitWindow]) -> some View {
        VStack(spacing: 5) {
            ForEach(windows) { row($0) }
        }
        .opacity(stale ? 0.6 : 1)
    }

    /// How old a reading is, once it is old enough to have missed use elsewhere.
    @ViewBuilder private var caption: some View {
        if let observed = limits?.observedAt, now.timeIntervalSince(observed) > 600 {
            Text(text.updated(observed.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)
                .locale(locale))))
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    /// A usage-based forecast would read as a promise, so a row says only
    /// what is left or used, as chosen, and when the window renews.
    private func row(_ window: AgentLimitWindow) -> some View {
        let pace = AgentLimitSupport.pace(for: window, now: now)
        let tint = agentLimitTint(provider, usedFraction: window.usedFraction)
        let remaining = display == .remaining
        let fraction = remaining ? window.remainingFraction : window.usedFraction
        let reset = AgentLimitSupport.displayedReset(window, now: now).map {
            (window.estimatedResetsAt == nil ? "" : "≈ ") + countdown(to: $0)
        }
        return VStack(alignment: .leading, spacing: 2) {
            NotchAgentLimitReading(title: label(window),
                                  share: NotchAgentSupport.limitShare(window, display: display, text: text),
                                  countdown: reset, tint: tint == provider.tint ? Color.white : tint)
            NotchAgentMeter(value: fraction, pace: pace.map { remaining ? 1 - $0.elapsed : $0.elapsed },
                            tint: tint, height: 4)
        }
        .help(help(window))
    }

    /// What the window covers: its length, or the model it is kept for.
    private func label(_ window: AgentLimitWindow) -> String {
        switch window.kind {
        case .session: return text.session
        case .weekly: return window.scope.map { "\(text.weekly) · \($0)" } ?? text.weekly
        case .other:
            guard let minutes = window.minutes else { return window.scope ?? text.readoutLimit }
            return AgentFormat.duration(TimeInterval(minutes) * 60, locale: locale, units: 1)
        }
    }

    /// How long until the window renews: days and hours, or hours and
    /// minutes, never seconds on a card that redraws every few. The day and
    /// time are in the tooltip.
    private func countdown(to date: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        return AgentFormat.duration(max(60, seconds), locale: locale, units: seconds >= 3600 ? 2 : 1)
    }

    private func help(_ window: AgentLimitWindow) -> String {
        var parts = [label(window), text.usedShare(AgentFormat.percent(window.usedFraction)),
                     text.left(AgentFormat.percent(window.remainingFraction))]
        if let resets = AgentLimitSupport.displayedReset(window, now: now) {
            parts.append(resets.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
            if window.estimatedResetsAt != nil { parts.append(text.estimated) }
        }
        if let observed = limits?.observedAt, now.timeIntervalSince(observed) > 600 {
            parts.append(text.updated(observed.formatted(.relative(presentation: .named).locale(locale))))
        }
        return parts.joined(separator: " · ")
    }

    /// Without a recent reading from the Claude app, the session still ends
    /// five hours after its first request, so the window itself is known.
    @ViewBuilder private var estimate: some View {
        if provider == .claude, let block = snapshot.claudeBlock {
            let length = block.end.timeIntervalSince(block.start)
            let amount = AgentFormat.cost(block.totals)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(text.session)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                    Label(countdown(to: block.end), systemImage: "arrow.clockwise")
                        .labelStyle(NotchAgentInlineLabel())
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    Text(amount)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .accessibilityLabel(text.costDescription(amount, partial: block.totals.hasPartialCost))
                }
                NotchAgentMeter(value: length > 0 ? now.timeIntervalSince(block.start) / length : 0,
                                tint: provider.tint, height: 4, dimmed: true)
            }
            .help(text.costDescription(text.estimated, partial: block.totals.hasPartialCost))
            setUpLimits
        } else if provider == .claude {
            Text(text.noSession).font(.system(size: 10.5)).foregroundStyle(.secondary)
            setUpLimits
        } else if provider == .opencode {
            let todayUsage = snapshot.usage(.today).byProvider[.opencode]
            if let todayUsage, todayUsage.tokens.total > 0 || todayUsage.requests > 0 || todayUsage.cost > 0 {
                let amount = AgentFormat.cost(todayUsage)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(text.period(.today))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer(minLength: 2)
                        Text(amount)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .accessibilityLabel(text.costDescription(amount, partial: todayUsage.hasPartialCost))
                    }
                    .help(todayUsage.hasPartialCost ? text.partialCostNote : text.valueNote)
                    HStack(spacing: 4) {
                        Text(AgentFormat.tokens(todayUsage.tokens.total))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                        if let rate = todayUsage.tokens.cacheHitRate, rate > 0 {
                            Text("· " + text.cached(AgentFormat.percent(rate)))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        lastUsed
                    }
                }
            } else {
                Text(text.noSession).font(.system(size: 10.5)).foregroundStyle(.secondary)
                lastUsed
            }
        } else {
            Text(text.waitingForLimits).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
            lastUsed
        }
    }

    /// Claude's plan limits come from Claude Code or the Claude app; the
    /// settings say how, and why Claude Code could not check.
    private var setUpLimits: some View {
        Button {
            NotchService.shared.openSettings(showing: .agents)
        } label: {
            Label(text.claudeLimitsHint, systemImage: "arrow.up.forward")
                .labelStyle(NotchAgentInlineLabel())
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(provider.tint)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var lastUsed: some View {
        if let last = snapshot.lastActivity[provider] {
            Text(last.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(locale)))
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
    }
}

/// A glyph and its words, closer together than a stock label.
private struct NotchAgentInlineLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

// MARK: Spending

/// The period it covers is chosen in the island's top row, which the trend,
/// models and projects follow too; the plan multiples take its place here.
private struct NotchAgentSpendCard: View {
    let snapshot: AgentUsageSnapshot
    let providers: [AgentProvider]
    let period: AgentPeriod
    let text: NotchAgentStrings

    var body: some View {
        let usage = snapshot.usage(period)
        let partial = snapshot.hasPartialCost(period)
        let amount = AgentFormat.cost(snapshot, for: period)
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 5) {
                NotchAgentCardHeader(title: text.spendCard, symbol: NotchAgentCard.spend.symbol) {
                    if period == .month { multiples(usage) }
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(amount)
                        .font(.system(size: 22, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(text.apiValue)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text.apiValue)
                .accessibilityValue(text.costDescription(amount, partial: partial))
                .help(partial ? text.partialCostNote : text.valueNote)
                split(usage)
                Text(footer(usage))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .help(text.saved(AgentFormat.cost(usage.total.savings)))
            }
        }
    }

    /// Thirty days of API value against a plan's monthly price.
    @ViewBuilder private func multiples(_ usage: AgentPeriodUsage) -> some View {
        HStack(spacing: 3) {
            ForEach(providers) { provider in
                if let plan = snapshot.plans[provider], let price = plan.monthlyPrice, price > 0,
                   let totals = usage.byProvider[provider], !totals.hasPartialCost, totals.cost > 0 {
                    let ratio = totals.cost / price
                    let multiple = ratio.formatted(.number.precision(.fractionLength(ratio < 10 ? 1 : 0))) + "×"
                    NotchAgentChip(text: multiple, tint: provider.tint)
                        .help(text.planMultiple(multiple, plan: "\(provider.displayName) \(plan.name)"))
                }
            }
        }
    }

    @ViewBuilder private func split(_ usage: AgentPeriodUsage) -> some View {
        let byCost = usage.fullyPriced
        let parts = providers.map { usage.byProvider[$0]?.weight(byCost: byCost) ?? 0 }
        let total = parts.reduce(0, +)
        let shown = parts.filter { $0 > 0 }.count
        GeometryReader { proxy in
            let gap: CGFloat = 2
            // Every agent keeps a visible sliver; the rest shares what is left.
            let room = max(0, proxy.size.width - gap * CGFloat(max(0, shown - 1)) - 4 * CGFloat(shown))
            HStack(spacing: gap) {
                if total <= 0 {
                    Capsule().fill(.white.opacity(0.13))
                } else {
                    ForEach(providers.indices, id: \.self) { index in
                        if parts[index] > 0 {
                            Capsule(style: .continuous).fill(providers[index].tint.opacity(0.9))
                                .frame(width: 4 + room * parts[index] / total)
                        }
                    }
                }
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    private func footer(_ usage: AgentPeriodUsage) -> String {
        var parts = [text.tokens(AgentFormat.tokens(usage.total.tokens.total))]
        if let rate = usage.total.tokens.cacheHitRate, rate > 0 { parts.append(text.cached(AgentFormat.percent(rate))) }
        return parts.joined(separator: " · ")
    }
}

// MARK: Now

private struct NotchAgentLiveCard: View {
    let snapshot: AgentUsageSnapshot
    let providers: [AgentProvider]
    let text: NotchAgentStrings
    @Environment(\.locale) private var locale

    var body: some View {
        let live = snapshot.live.filter { providers.contains($0.provider) }
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 7) {
                NotchAgentCardHeader(title: text.liveCard, symbol: NotchAgentCard.live.symbol,
                                     tint: live.first?.provider.tint ?? .secondary) {
                    HStack(spacing: 4) {
                        if live.count > 2 { NotchAgentChip(text: "+\(live.count - 2)") }
                        if let first = live.first { NotchAgentPulse(tint: first.provider.tint, size: 5) }
                    }
                }
                if live.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(providers) { idleRow($0) }
                    }
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(live.prefix(2)) { row($0, now: context.date) }
                        }
                    }
                }
            }
        }
    }

    private func row(_ session: AgentLiveSession, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                NotchAgentGlyph(provider: session.provider, size: 9)
                Text(session.project.isEmpty ? session.provider.displayName : session.project)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(AgentFormat.clock(now.timeIntervalSince(session.started)))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(session.provider.tint)
            }
            // Tokens the agent wrote, as its own window counts them; every
            // call also reads the whole context again, which the tooltip and
            // the cost include.
            if session.provider != .cursor {
                Text([AgentPricing.displayName(session.model),
                      session.tokens.output > 0 ? text.written(AgentFormat.tokens(session.tokens.output)) : "",
                      session.cost > 0 ? AgentFormat.cost(session.cost) : ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .help(session.provider == .cursor ? session.provider.displayName : text.tokens(AgentFormat.tokens(session.tokens.total)) + " · "
              + text.cached(AgentFormat.percent(session.tokens.cacheHitRate ?? 0)))
    }

    private func idleRow(_ provider: AgentProvider) -> some View {
        HStack(spacing: 5) {
            NotchAgentGlyph(provider: provider, size: 9, working: false)
            Text(provider.displayName).font(.system(size: 10.5, weight: .medium))
            Spacer(minLength: 4)
            Text(snapshot.lastActivity[provider].map {
                $0.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(locale))
            } ?? text.idle)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

// MARK: Trend

private struct NotchAgentTrendCard: View {
    let snapshot: AgentUsageSnapshot
    let providers: [AgentProvider]
    let period: AgentPeriod
    let text: NotchAgentStrings
    @State private var hovered: Date?
    @Environment(\.locale) private var locale

    private var buckets: [AgentBucket] {
        period == .today ? snapshot.hours : Array(snapshot.days.suffix(period.days))
    }

    var body: some View {
        let byCost = snapshot.usage(period).fullyPriced
        let caption = self.caption(byCost: byCost)
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 6) {
                NotchAgentCardHeader(title: text.trendCard, symbol: NotchAgentCard.trend.symbol) {
                    Text(caption.reading)
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityLabel(text.costDescription(caption.reading, partial: caption.partial))
                }
                NotchAgentBars(buckets: buckets, providers: providers, byCost: byCost, hovered: $hovered)
                axis
            }
        }
    }

    private func caption(byCost: Bool) -> (reading: String, partial: Bool) {
        let buckets = self.buckets
        if let hovered, let bucket = buckets.first(where: { $0.start == hovered }) {
            // A pointed-at bar reads its tokens beside its cost.
            let total = bucket.total
            let partial = byCost && snapshot.hasPartialCost(total, byProvider: bucket.byProvider)
            let tokens = text.tokens(AgentFormat.tokens(total.tokens.total))
            let value = byCost ? AgentFormat.cost(total.cost, partial: partial) + " · " + tokens : tokens
            return (label(bucket.start, long: true) + " · " + value, partial)
        }
        let total = snapshot.usage(period).total
        let partial = byCost && snapshot.hasPartialCost(period)
        let value = byCost ? AgentFormat.cost(total.cost, partial: partial)
            : text.tokens(AgentFormat.tokens(total.tokens.total))
        return (text.period(period) + " · " + value, partial)
    }

    private func label(_ date: Date, long: Bool) -> String {
        if period == .today { return date.formatted(.dateTime.hour().locale(locale)) }
        if period == .week, !long { return date.formatted(.dateTime.weekday(.narrow).locale(locale)) }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
    }

    /// Every bar a letter over a week; the ends and the middle otherwise.
    private var axis: some View {
        let marks: [Int] = period == .week ? Array(buckets.indices)
            : buckets.isEmpty ? [] : [0, buckets.count / 2, buckets.count - 1]
        return HStack(spacing: 0) {
            if period == .week {
                ForEach(marks, id: \.self) { index in
                    Text(label(buckets[index].start, long: false)).frame(maxWidth: .infinity)
                }
            } else {
                ForEach(Array(marks.enumerated()), id: \.offset) { position, index in
                    if position > 0 { Spacer(minLength: 4) }
                    Text(label(buckets[index].start, long: false))
                }
            }
        }
        .font(.system(size: 8.5, weight: .medium))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
        .frame(height: 10)
    }
}

// MARK: Models and projects

private struct NotchAgentShareCard: View {
    let title: String
    let symbol: String
    let shares: [AgentShare]
    let byCost: Bool
    let text: NotchAgentStrings

    var body: some View {
        let shown = Array(shares.prefix(3))
        let peak = max(shown.map { $0.totals.weight(byCost: byCost) }.max() ?? 0, .leastNonzeroMagnitude)
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 6) {
                NotchAgentCardHeader(title: title, symbol: symbol)
                if shown.isEmpty {
                    Text(text.noActivity).font(.system(size: 10.5)).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 5) {
                        ForEach(shown) { share in row(share, peak: peak) }
                    }
                }
            }
        }
    }

    private func row(_ share: AgentShare, peak: Double) -> some View {
        let weight = share.totals.weight(byCost: byCost)
        let tint = share.provider?.tint ?? .white
        let tokens = AgentFormat.tokens(share.totals.tokens.total)
        let amount = AgentFormat.cost(share.totals)
        let reading = text.costDescription([share.name, text.tokens(tokens), amount].joined(separator: " · "),
                                           partial: share.totals.hasPartialCost)
        return HStack(spacing: 6) {
            Text(share.name)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Capsule(style: .continuous)
                .fill(tint.opacity(0.85))
                .frame(width: max(3, 44 * weight / peak), height: 4)
                .frame(width: 44, alignment: .leading)
            Text(byCost ? amount : tokens)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 40, alignment: .trailing)
        }
        .frame(height: 14)
        .accessibilityRepresentation { Text(verbatim: reading) }
        .help(reading)
    }
}

// MARK: Activity

private struct NotchAgentActivityCard: View {
    let snapshot: AgentUsageSnapshot
    let text: NotchAgentStrings
    @State private var hovered: Date?
    @Environment(\.locale) private var locale

    private func hasActivity(_ day: AgentBucket) -> Bool {
        day.observedCursorActivity || day.byProvider.values.contains { $0.requests > 0 }
    }

    /// Days in a row with any use, counting today only once it has some.
    private var streak: Int {
        var count = 0
        for day in snapshot.days.reversed() {
            if hasActivity(day) { count += 1 }
            else if count > 0 || day.id != snapshot.days.last?.id { break }
        }
        return count
    }

    var body: some View {
        let total = snapshot.historyTotal
        let byCost = total.unpriced == 0
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 6) {
                NotchAgentCardHeader(title: text.activityCard, symbol: NotchAgentCard.activity.symbol) {
                    if streak > 1 {
                        Label("\(streak)", systemImage: "flame.fill")
                            .labelStyle(NotchAgentInlineLabel())
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.orange)
                            .help(text.streak)
                            .accessibilityLabel(text.streak)
                            .accessibilityValue("\(streak)")
                    }
                }
                GeometryReader { proxy in
                    let map = NotchAgentHeatmap.width(height: proxy.size.height, days: snapshot.days)
                    HStack(alignment: .top, spacing: 14) {
                        NotchAgentHeatmap(days: snapshot.days, byCost: byCost, hovered: $hovered)
                            .frame(width: map, height: proxy.size.height)
                        figures(total: total, byCost: byCost)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
    }

    /// The total for the whole map, its active days and its busiest day; a
    /// hovered day takes the place of the busiest one.
    private func figures(total: AgentTotals, byCost: Bool) -> some View {
        let activeDays = snapshot.days.lazy.filter(hasActivity).count
        let busiest = snapshot.days.lazy.filter { $0.total.requests > 0 }
            .max { $0.total.weight(byCost: byCost) < $1.total.weight(byCost: byCost) }
        let pointed = hovered.flatMap { date in snapshot.days.first { $0.start == date } }
        let partial = byCost && total.hasPartialCost
        let amount = value(total, byCost: byCost, partial: partial)
        return VStack(alignment: .leading, spacing: 2) {
            Text(amount)
                .font(.system(size: 17, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityLabel(text.costDescription(amount, partial: partial))
            Text(AgentFormat.span(days: snapshot.days.count, locale: locale))
                .font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            figure(text.activeDays, "\(activeDays)")
            if let day = pointed ?? busiest {
                let dayPartial = byCost && day.total.hasPartialCost
                let date = day.start.formatted(.dateTime.day().month(.abbreviated).locale(locale))
                figure(pointed == nil ? text.busiestDay : day.start.formatted(.dateTime.weekday(.wide).locale(locale)),
                       date + " · " + value(day.total, byCost: byCost, partial: dayPartial), partial: dayPartial)
            }
        }
    }

    private func figure(_ label: String, _ value: String, partial: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).monospacedDigit().lineLimit(1)
                .accessibilityLabel(text.costDescription(value, partial: partial))
        }
        .font(.system(size: 10, weight: .medium))
        .minimumScaleFactor(0.85)
    }

    private func value(_ totals: AgentTotals, byCost: Bool, partial: Bool) -> String {
        byCost ? AgentFormat.cost(totals.cost, partial: partial) : AgentFormat.tokens(totals.tokens.total)
    }
}

// MARK: Resets

/// Codex's banked resets: how many the account holds, when the next one
/// expires, and a use that asks first. Cancel takes the place of the button
/// that asked, so a double click never spends one.
private struct NotchAgentResetsCard: View {
    let now: Date
    let text: NotchAgentStrings
    @ObservedObject private var resets: AgentCodexResetService

    init(now: Date, text: NotchAgentStrings, profile: CodexAccountProfile? = nil) {
        self.now = now
        self.text = text
        _resets = ObservedObject(wrappedValue: AgentCodexResetService.account(profile))
    }
    @ObservedObject private var l10n = L10n.shared
    @State private var confirming = false
    @Environment(\.locale) private var locale

    private let tint = AgentProvider.codex.tint

    /// What a use did stays on the card for a minute.
    private var finished: AgentCodexResetService.Finished? {
        resets.finished.flatMap { now.timeIntervalSince($0.date) < 60 ? $0 : nil }
    }

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(text.resetsCard)
                        .font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                    if let summary = resets.summary {
                        Text(summary.available.formatted(.number.locale(locale)))
                            .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(tint)
                    }
                    if resets.checking { ProgressView().controlSize(.mini) }
                    if let summary = resets.summary, summary.available > 0,
                       !resets.redeeming, !confirming, finished == nil {
                        useButton
                    }
                    Spacer(minLength: 0)
                }
                content
            }
        }
        .padding(.vertical, 8)
        .help(text.resetsHelp)
        .onAppear { resets.refreshIfStale() }
        // A count that changed while the question was open asks again.
        .onChange(of: resets.summary?.available) { _, _ in confirming = false }
    }

    @ViewBuilder private var content: some View {
        if resets.redeeming {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                line(text.resetting)
            }
        } else if confirming, let summary = resets.summary, summary.available > 0 {
            action(text.resetConfirm, emphasized: true) {
                pill(FeatureStrings.clipboard(l10n.language).cancel, prominent: false) { confirming = false }
                pill(text.confirmReset) {
                    confirming = false
                    resets.redeem()
                }
            }
        } else if let finished {
            if finished.outcome == nil, let summary = resets.summary, summary.available > 0 {
                // Trying again repeats the same use, which never spends a second reset.
                VStack(alignment: .leading, spacing: 0) {
                    outcome(nil)
                    Spacer(minLength: 4)
                    useButton
                }
            } else {
                outcome(finished.outcome)
            }
        } else if resets.summary == nil, let failure = resets.failure {
            action(message(failure)) {
                pill(FeatureStrings.notchMusicExtras(l10n.language).retry, prominent: false) {
                    resets.refresh(searchingShell: failure == .missing)
                }
            }
        } else if let summary = resets.summary {
            if summary.available > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(summary.resets) { reset in
                        VStack(alignment: .leading, spacing: 3) {
                            if let title = reset.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(title).font(.system(size: 10, weight: .medium))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let description = reset.description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(description).font(.system(size: 9)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: "hourglass")
                                if let date = reset.expiresAt {
                                    expiration(date)
                                } else {
                                    Text("—")
                                }
                            }
                            .font(.system(size: 10)).monospacedDigit()
                            .foregroundStyle(reset.expiresAt.map { $0.timeIntervalSince(now) < 86_400 } == true ? Color.orange : Color.secondary)
                            .help(reset.expiresAt.map { $0.formatted(.dateTime.day().month(.wide).year().hour().minute().timeZone().locale(locale)) } ?? "—")
                        }
                    }
                }
            } else {
                line(text.resetsNone)
            }
        }
    }

    private func expiration(_ date: Date) -> some View {
        let absolute = date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(locale))
        let relative = date.formatted(.relative(presentation: .named).locale(locale))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(absolute)
                Text(relative).font(.system(size: 9))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(absolute)
                Text(relative).font(.system(size: 9))
            }
        }
    }

    private var useButton: some View {
        pill(text.useReset, symbol: "arrow.counterclockwise") { confirming = true }
    }

    /// A line above the card's buttons, which keep to its bottom edge.
    private func action<Buttons: View>(_ message: String, emphasized: Bool = false, tint: Color? = nil,
                                       @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !message.isEmpty {
                Text(message)
                    .font(.system(size: 10.5, weight: emphasized ? .medium : .regular))
                    .foregroundStyle(tint.map { AnyShapeStyle($0) }
                                     ?? (emphasized ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(.secondary)))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) { buttons() }
        }
    }

    @ViewBuilder private func outcome(_ outcome: AgentCodexServer.Outcome?) -> some View {
        switch outcome {
        case .reset?:
            line(text.resetDone, symbol: "checkmark.circle.fill", tint: .green)
        case .nothingToReset?:
            line(text.resetNotNeeded, symbol: "info.circle.fill", tint: .secondary)
        case .alreadyRedeemed?:
            line(text.resetTaken, symbol: "info.circle.fill", tint: .secondary)
        case .noCredit?:
            line(text.resetsNone)
        case nil:
            line(text.resetFailed, symbol: "exclamationmark.circle.fill", tint: .orange)
        }
    }

    private func message(_ failure: AgentCodexServer.Failure) -> String {
        switch failure {
        case .missing: return text.resetsNeedCodex
        case .needsSignIn: return text.resetsSignIn
        case .outdated: return text.resetsUpdate
        case .unreachable, .refused: return text.resetsCheckFailed
        }
    }

    private func line(_ message: String, symbol: String? = nil, tint: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let symbol { Image(systemName: symbol).foregroundStyle(tint) }
            Text(message).foregroundStyle(symbol == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white.opacity(0.9)))
        }
        .font(.system(size: 10.5, weight: .medium))
        .lineLimit(2)
        .minimumScaleFactor(0.85)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func pill(_ title: String, symbol: String? = nil, prominent: Bool = true,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                // A narrow island shrinks a long label before cutting it.
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(prominent ? AnyShapeStyle(tint) : AnyShapeStyle(.white.opacity(0.85)))
            .padding(.horizontal, 9)
            .frame(height: 20)
            .background(prominent ? tint.opacity(0.2) : .white.opacity(0.1), in: Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 10))
    }
}
