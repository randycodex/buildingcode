import SwiftUI

struct EmptyWorkspaceAction: View {
    let title: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.headline).multilineTextAlignment(.center)
            Button(action: action) {
                Text(actionTitle).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 20).frame(minHeight: 44)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .background(Color.primary, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding()
        .frame(maxWidth: .infinity)
    }
}

struct NoInternetRetry: View {
    let retry: () -> Void

    var body: some View {
        Button(action: retry) {
            Text("No internet. Try again.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

enum ListTimestamp {
    private static let fractionalSeconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeSeconds = Date.ISO8601FormatStyle()

    static func date(from value: String) -> Date? {
        (try? fractionalSeconds.parse(value)) ?? (try? wholeSeconds.parse(value))
    }
}

enum ListSelectionMotion {
    static func run(reduceMotion: Bool, _ change: () -> Void) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.36), change)
    }
}

struct ToolbarActionIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .resizable()
            .scaledToFit()
            .frame(width: CodeScreenMetrics.toolbarIconPointSize, height: CodeScreenMetrics.toolbarIconPointSize)
            .frame(width: CodeScreenMetrics.toolbarButtonSize, height: CodeScreenMetrics.toolbarButtonSize)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

struct EditToolbarItem: ToolbarContent {
    let label: String
    let identifier: String
    var isDisabled = false
    let action: () -> Void

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            item.sharedBackgroundVisibility(.hidden)
        } else {
            item
        }
    }

    private var item: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: action) {
                ToolbarActionIcon(systemImage: "pencil")
                    .foregroundStyle(Color.appChrome)
            }
            .buttonStyle(.plain)
            .codeLiquidGlassCircle()
            .disabled(isDisabled)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
        }
    }
}

struct IconToolbarGroup<Actions: View>: ToolbarContent {
    @ViewBuilder let actions: () -> Actions

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            trailingItem.sharedBackgroundVisibility(.hidden)
        } else {
            trailingItem
        }
    }

    private var trailingItem: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 0, content: actions)
                .buttonStyle(.plain)
                .codeLiquidGlassCapsule()
        }
    }
}

/// The rightmost project action keeps its identity as the navigation bar changes screens.
struct ProjectPrimaryToolbarItem: ToolbarContent {
    let title: String
    let systemImage: String
    var accessibilityID: String? = nil
    var isPlaceholder = false
    var isDisabled = false
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(id: "project-primary-action", placement: .topBarTrailing) {
            Button(title, systemImage: systemImage, action: action)
                .labelStyle(.iconOnly)
                .tint(Color.appChrome)
                .accessibilityLabel(title)
                .accessibilityIdentifier(accessibilityID ?? title)
                .disabled(isPlaceholder || isDisabled)
                .accessibilityHidden(isPlaceholder)
        }
    }
}

struct ListSelectionToolbar<Actions: View>: ToolbarContent {
    let selectedCount: Int
    let availableCount: Int
    var isBusy = false
    let cancel: () -> Void
    let selectAll: () -> Void
    let deselectAll: () -> Void
    @ViewBuilder let actions: () -> Actions

    private var allSelected: Bool { availableCount > 0 && selectedCount == availableCount }

    @ToolbarContentBuilder var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Cancel", action: cancel)
                .tint(Color.appChrome)
                .disabled(isBusy)
        }
        ToolbarItem(placement: .principal) {
            Text("\(selectedCount) selected")
                .font(.headline)
                .lineLimit(1)
                .accessibilityIdentifier("list-selection-count")
        }
        IconToolbarGroup {
            Button(action: allSelected ? deselectAll : selectAll) {
                ToolbarActionIcon(systemImage: allSelected ? "circle" : "checkmark.circle")
            }
            .accessibilityLabel(allSelected ? "Deselect All" : "Select All")
            .tint(Color.appChrome)
            .disabled(availableCount == 0 || isBusy)

            actions()
                .disabled(selectedCount == 0 || isBusy)
        }
    }
}

struct ListSelectButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ToolbarActionIcon(systemImage: "checklist")
        }
        .accessibilityLabel(title)
        .tint(Color.appChrome)
    }
}

struct ListSelectionIndicator: View {
    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.body.weight(.semibold))
            .foregroundStyle(isSelected ? Color.appChrome : Color.secondary)
            .frame(width: 24, height: 24)
            .transition(.opacity)
            .accessibilityHidden(true)
    }
}

struct HistoryListDates {
    private let calendar = Calendar.current
    private let sevenDaysAgo: Date?
    private let thirtyDaysAgo: Date?
    private let currentYear: Int
    private let month = DateFormatter()
    private let monthAndYear = DateFormatter()

    init(now: Date = Date(), separateLastWeek: Bool = true) {
        sevenDaysAgo = separateLastWeek ? calendar.date(byAdding: .day, value: -7, to: now) : nil
        thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now)
        currentYear = calendar.component(.year, from: now)
        month.dateFormat = "MMMM"
        monthAndYear.dateFormat = "MMMM yyyy"
    }

    func label(for date: Date?) -> String {
        guard let date else { return "Earlier" }
        if let sevenDaysAgo, date >= sevenDaysAgo { return "7 days" }
        if let thirtyDaysAgo, date >= thirtyDaysAgo { return "30 days" }
        let formatter = calendar.component(.year, from: date) == currentYear ? month : monthAndYear
        return formatter.string(from: date)
    }
}

struct HistoryListGroupLabel: View {
    let title: String
    let first: Bool
    let horizontalInset: CGFloat

    var body: some View {
        Text(title)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("history-list-group")
            .padding(.top, first ? 0 : 20)
            .listRowInsets(EdgeInsets(top: 12, leading: horizontalInset, bottom: 8, trailing: horizontalInset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

struct HistoryListRow<Options: View>: View {
    let title: String
    let horizontalInset: CGFloat
    let isSelected: Bool?
    let identifier: String
    let action: () -> Void
    @ViewBuilder let options: () -> Options

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: action) {
                HStack(alignment: .top, spacing: 12) {
                    if let isSelected {
                        ListSelectionIndicator(isSelected: isSelected)
                    }
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isSelected.map { $0 ? "Selected" : "Not selected" } ?? "")
            .accessibilityAddTraits(isSelected == true ? .isSelected : [])
            .accessibilityIdentifier(identifier)
            options()
        }
        .listRowInsets(EdgeInsets(top: 0, leading: horizontalInset, bottom: 0, trailing: horizontalInset))
        .listRowBackground(Color.clear)
        .listRowSeparator(.visible, edges: .bottom)
    }
}

struct HistoryListOptionsIcon: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .font(.body)
            .foregroundStyle(.secondary)
            .frame(width: 44, height: 48)
            .contentShape(Rectangle())
    }
}

// Back only the active input, leaving the glass rim and surrounding content visible.
struct GlassInputBacking<S: InsettableShape>: View {
    let shape: S
    let isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        shape.inset(by: 1)
            .fill(Color(uiColor: .systemBackground))
            .opacity(isFocused ? (reduceTransparency ? 1 : 0.65) : 0)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isFocused)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct CodeSearchBar<Field: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let showsClearButton: Bool
    let clearTitle: String
    let clear: () -> Void
    let isFocused: Bool
    var whiteForegroundInDarkMode = false
    @ViewBuilder let field: (Color?) -> Field

    private var foreground: Color? {
        whiteForegroundInDarkMode && colorScheme == .dark ? .white : nil
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(foreground ?? .secondary)
                .accessibilityHidden(true)
            field(foreground)
                .foregroundColor(foreground)
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if showsClearButton {
                SearchFieldClearButton(title: clearTitle, action: clear)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: CodeScreenMetrics.bottomControlHeight)
        .background { GlassInputBacking(shape: Capsule(), isFocused: isFocused) }
        .codeLiquidGlassCapsule()
        .accessibilityElement(children: .contain)
    }
}

struct CodeGlassSectionPicker<Selection: Hashable>: View {
    let title: String
    let identifier: String
    @Binding var selection: Selection
    let leading: Selection
    let trailing: Selection
    let label: (Selection) -> String

    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .caption) private var height = CodeScreenMetrics.sectionSelectorHeight

    var body: some View {
        HStack(spacing: 0) {
            segment(leading, identifier: "\(identifier)-leading")
            segment(trailing, identifier: "\(identifier)-trailing")
        }
        .codeGlassSegmentedTrack(leadingSelected: selection == leading)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }

    private func segment(_ value: Selection, identifier: String) -> some View {
        Button {
            selection = value
        } label: {
            Text(label(value))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(minHeight: max(CodeScreenMetrics.sectionSelectorHeight, height))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(selection == value ? .isSelected : [])
    }
}

private struct CodeGlassSegmentedTrack: ViewModifier {
    let leadingSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geometry in
                    let segmentWidth = geometry.size.width / 2
                    let isLeft = leadingSelected == (layoutDirection == .leftToRight)
                    indicator
                        .frame(width: max(0, segmentWidth - 6), height: max(0, geometry.size.height - 6))
                        .position(x: segmentWidth * (isLeft ? 0.5 : 1.5), y: geometry.size.height / 2)
                        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: leadingSelected)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .codeLiquidGlassCapsule()
    }

    @ViewBuilder
    private var indicator: some View {
        let highlight = Capsule().fill(Color.primary.opacity(0.15))
        if #available(iOS 26.0, *) {
            highlight.glassEffect(.clear, in: Capsule())
        } else {
            highlight
        }
    }
}

extension View {
    func codeGlassSegmentedTrack(leadingSelected: Bool) -> some View {
        modifier(CodeGlassSegmentedTrack(leadingSelected: leadingSelected))
    }

    @ViewBuilder
    func codeSoftTopScrollEdges(isEnabled: Bool = true) -> some View {
        if #available(iOS 26.0, *), isEnabled {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }

    @ViewBuilder
    func codePinnedTopBar<Bar: View>(@ViewBuilder content: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            codeSoftTopScrollEdges()
                .safeAreaBar(edge: .top, spacing: 0, content: content)
        } else {
            safeAreaInset(edge: .top, spacing: 0) {
                content().background {
                    CodeTopEdgeMaterial().ignoresSafeArea(.container, edges: .top)
                }
            }
        }
    }

    func codeNavigationTopScrollEdge(hidesEffect: Bool = false) -> some View {
        modifier(CodeNavigationTopScrollEdge(hidesEffect: hidesEffect))
    }

    func codeReaderNavigationBackground(standardVisibility: Visibility? = nil) -> some View {
        modifier(CodeReaderNavigationBackground(standardVisibility: standardVisibility))
    }

    @ViewBuilder
    func codeTransparentBottomScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .bottom)
        } else {
            self
        }
    }

    func codePlacementAboveTabBar() -> some View {
        codeTabAlignedHorizontalPadding()
            .padding(.bottom, CodeScreenMetrics.bottomControlTabBarGap)
    }
}

private struct TabNavigationHorizontalInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var tabNavigationHorizontalInset: CGFloat {
        get { self[TabNavigationHorizontalInsetKey.self] }
        set { self[TabNavigationHorizontalInsetKey.self] = newValue }
    }
}

extension View {
    func codeFloatingTabNavigationViewport() -> some View {
        let inset = CodeScreenMetrics.floatingTabNavigationInset
        return padding(.horizontal, inset)
            .environment(\.tabNavigationHorizontalInset, inset)
            .background(CodeAppBackdrop.color.ignoresSafeArea())
    }

    func codeTabAlignedHorizontalPadding() -> some View {
        modifier(TabAlignedHorizontalPadding())
    }
}

private struct TabAlignedHorizontalPadding: ViewModifier {
    @Environment(\.tabNavigationHorizontalInset) private var viewportInset

    func body(content: Content) -> some View {
        content.padding(.horizontal, CodeScreenMetrics.bottomControlHorizontalPadding - viewportInset)
    }
}

private struct CodeNavigationTopScrollEdge: ViewModifier {
    let hidesEffect: Bool
    @Environment(\.isEvidenceReaderCard) private var isEvidenceReaderCard

    func body(content: Content) -> some View {
        if hidesEffect {
            if #available(iOS 26.0, *) {
                content.clipped().scrollEdgeEffectHidden(true, for: .top)
            } else {
                content.clipped()
            }
        } else if #available(iOS 26.0, *) {
            content.codeSoftTopScrollEdges()
        } else if isEvidenceReaderCard {
            content
        } else {
            content.overlay(alignment: .top) {
                GeometryReader { proxy in
                    CodeTopEdgeMaterial()
                        .frame(height: proxy.safeAreaInsets.top)
                        .ignoresSafeArea(.container, edges: .top)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

private struct CodeReaderNavigationBackground: ViewModifier {
    let standardVisibility: Visibility?
    @Environment(\.isEvidenceReaderCard) private var isEvidenceReaderCard
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if isEvidenceReaderCard {
            content
                .toolbarBackground(Color(uiColor: EvidenceReaderCardSurface.color(for: colorScheme)), for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        } else if let standardVisibility {
            content.toolbarBackground(standardVisibility, for: .navigationBar)
        } else {
            content
        }
    }
}

private struct CodeTopEdgeMaterial: View {
    var body: some View {
        Rectangle()
            .fill(.regularMaterial)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.42),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
    }
}

private struct SearchFieldClearButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct SheetCloseButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button("Close", action: action)
            .accessibilityLabel(title)
    }
}

/// Only explicit trips between workspaces participate. Ordinary pushes use the
/// navigation controller's own stack, including its interactive pop gesture.
struct WorkspaceBackButton: View {
    @ObservedObject var library: CodeLibraryViewModel
    var prepare: () async -> Bool = { true }

    var body: some View {
        if let visit = library.previousVisit {
            Button { returnTo(visit) } label: {
                ToolbarActionIcon(systemImage: "chevron.left")
            }
            .accessibilityLabel("Back to \(visit.title)")
            .accessibilityIdentifier("workspace-return")
            .contextMenu {
                ForEach(library.visits.reversed()) { step in
                    Button("Back to \(step.title)") { returnTo(step) }
                }
            }
        }
    }

    private func returnTo(_ visit: CodeLibraryViewModel.WorkspaceVisit) {
        Task { if await prepare() { library.goBack(to: visit) } }
    }
}

extension View {
    func workspaceBackSwipe(_ library: CodeLibraryViewModel, enabled: Bool,
                            prepare: @escaping () async -> Bool = { true }) -> some View {
        simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard enabled, value.startLocation.x < 24, value.translation.width > 72,
                  abs(value.translation.height) < value.translation.width * 0.55,
                  value.predictedEndTranslation.width > 72 else { return }
            let visit = library.previousVisit
            Task { @MainActor in if await prepare(), let visit { library.goBack(to: visit) } }
        }, including: enabled ? .all : .subviews)
    }
}
