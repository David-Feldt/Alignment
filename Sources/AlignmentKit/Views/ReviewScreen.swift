import SwiftUI

/// The dashboard: day navigation, scorecard tiles, hour-by-hour lanes and the
/// activity trend. Suggestions come only from an assistant, over MCP.
public struct ReviewScreen: View {
    @Environment(AppState.self) private var state

    public init() {}

    public var body: some View {
        @Bindable var state = state

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    DayNavigator()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .overlay(alignment: .trailing) { ReloadButton() }
                    DayTiles()
                    ReviewDayLanes()
                    ActivityGraph()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(AlignmentTheme.background)
            .refreshable { await state.refreshAll() }
            .navigationTitle("")
            .inlineNavigationTitle()
            .hiddenNavigationBar()
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { state.errorMessage != nil },
                set: { if !$0 { state.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { state.errorMessage = nil }
        } message: {
            Text(state.errorMessage ?? "")
        }
    }
}

struct ReloadButton: View {
    @Environment(AppState.self) private var state
    @State private var isReloading = false

    var body: some View {
        Button {
            isReloading = true
            Task {
                await state.reload()
                isReloading = false
            }
        } label: {
            Image(systemName: "arrow.clockwise")
                .foregroundStyle(AlignmentTheme.textSecondary)
                .opacity(isBusy ? 0 : 1)
                .overlay { if isBusy { ProgressView().controlSize(.small) } }
                .padding(8)
        }
        .disabled(isBusy || state.isLoading)
        .accessibilityLabel(isBusy ? "Reloading" : "Reload")
    }

    private var isBusy: Bool { isReloading || state.isSyncingHub }
}

/// Day navigation with a calendar picker for jumping to today or a past day.
struct DayNavigator: View {
    @Environment(AppState.self) private var state
    @State private var showingCalendar = false
    @State private var pickedDate = Date()

    var body: some View {
        HStack(spacing: 8) {
            Button {
                Task { await state.goToPreviousDay() }
            } label: {
                Image(systemName: "chevron.left")
                    .foregroundStyle(AlignmentTheme.textSecondary)
                    .padding(8)
            }

            Button {
                pickedDate = state.selectedDate
                showingCalendar = true
            } label: {
                Text(label.uppercased())
                    .font(.alignmentLabel)
                    .tracking(1.2)
                    .foregroundStyle(state.isViewingToday ? AlignmentTheme.textPrimary : AlignmentTheme.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
            .accessibilityLabel("Choose review date")
            .accessibilityValue(state.selectedDate.formatted(date: .complete, time: .omitted))
            .popover(isPresented: $showingCalendar) {
                DatePicker(
                    "Review date",
                    selection: $pickedDate,
                    in: ...Date(),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .tint(AlignmentTheme.accent)
                .padding()
                .frame(width: 320)
                .presentationCompactAdaptation(.popover)
                .onChange(of: pickedDate) { _, date in
                    showingCalendar = false
                    Task { await state.selectDate(Calendar.current.startOfDay(for: date)) }
                }
            }

            Button {
                Task { await state.goToNextDay() }
            } label: {
                Image(systemName: "chevron.right")
                    .foregroundStyle(state.canGoForward ? AlignmentTheme.textSecondary : AlignmentTheme.border)
                    .padding(8)
            }
            .disabled(!state.canGoForward)
        }
    }

    private var label: String {
        let date = state.selectedDate
        let short = date.formatted(.dateTime.month(.abbreviated).day())
        if Calendar.current.isDateInToday(date) { return "Today · \(short)" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday · \(short)" }
        return "\(date.formatted(.dateTime.weekday(.wide))) · \(short)"
    }
}
