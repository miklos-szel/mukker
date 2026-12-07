import SwiftUI

/// The month calendar that sits at the top of the menu bar menu, hosted in an
/// `NSMenuItem`'s view.
///
/// Everything it draws comes from `CalendarMenuModel`; the grid geometry is
/// `CalendarGrid`'s. Read-only: paging and selecting a day are the only
/// interactions, and selecting a day is what the event rows below follow.
struct CalendarMenuView: View {
    @ObservedObject var model: CalendarMenuModel
    @ObservedObject private var settings = CalendarSettings.shared

    /// Square cells, and the week rows carry **no** spacing: `MonthOutlineShape`
    /// assumes a uniform grid, and a gap between rows would break its steps.
    /// Wide enough that the calendar, not a text row, is the menu's widest item —
    /// so the grid fills the menu instead of floating in it.
    private let cell = CGSize(width: 26, height: 24)
    private let weekNumberWidth: CGFloat = 18
    private let weekNumberGap: CGFloat = 4
    private let horizontalPadding: CGFloat = 13

    private var weekGutterWidth: CGFloat {
        settings.showsWeekNumbers ? (weekNumberWidth + weekNumberGap) : 0
    }

    init(model: CalendarMenuModel) {
        self.model = model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            grid
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.top, 6)
        .padding(.bottom, 9)
        // A fixed width inside a hosting view AppKit stretches to the menu's own
        // (the menu is as wide as its widest text item), so the calendar sits
        // centred in whatever is left over rather than pinned to one edge.
        .frame(width: horizontalPadding * 2 + cell.width * CGFloat(CalendarGrid.columns) + weekGutterWidth,
               alignment: .leading)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 0) {
            Text(model.monthTitle)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            CalendarPagerButton(symbol: "arrowtriangle.left.fill", size: 9, help: "Previous month") {
                model.showPreviousMonth()
            }
            CalendarPagerButton(symbol: "circle.fill", size: 6, help: "Today") {
                model.goToToday()
            }
            .opacity((model.isShowingOtherMonth || !model.isTodaySelected) ? 1 : 0.35)
            CalendarPagerButton(symbol: "arrowtriangle.right.fill", size: 9, help: "Next month") {
                model.showNextMonth()
            }
        }
    }

    // MARK: - Grid

    private var grid: some View {
        VStack(spacing: 0) {
            weekdayHeader
                .padding(.bottom, 2)
            weeks
                .overlay(alignment: .topLeading) { monthOutline }
        }
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            if settings.showsWeekNumbers {
                Color.clear.frame(width: weekGutterWidth, height: 1)
            }
            ForEach(Array(model.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: cell.width)
            }
        }
    }

    private var weeks: some View {
        VStack(spacing: 0) {
            ForEach(0..<CalendarGrid.rows, id: \.self) { row in
                HStack(spacing: 0) {
                    if settings.showsWeekNumbers {
                        Text(weekNumber(row))
                            .font(.system(size: 8.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .frame(width: weekNumberWidth, alignment: .trailing)
                            .padding(.trailing, weekNumberGap)
                    }
                    ForEach(days(inRow: row)) { day in
                        dayCell(day)
                    }
                }
            }
        }
    }

    /// The frame around the month itself. Sized to the week rows and offset past
    /// the week-number gutter, so it lands exactly on the day cells' boundaries.
    /// Inset by half the stroke width so the outline stays cleanly within bounds.
    @ViewBuilder private var monthOutline: some View {
        if let span = CalendarGrid.monthSpan(in: model.days) {
            let strokeWidth: CGFloat = 1.5
            MonthOutlineShape(span: span, cell: cell, inset: strokeWidth / 2)
                .stroke(Color.primary.opacity(0.8), lineWidth: strokeWidth)
                .frame(width: cell.width * CGFloat(CalendarGrid.columns),
                       height: cell.height * CGFloat(CalendarGrid.rows))
                .offset(x: weekGutterWidth)
                // The day cells underneath are buttons; the frame is decoration.
                .allowsHitTesting(false)
        }
    }

    private func days(inRow row: Int) -> [CalendarDay] {
        let start = row * CalendarGrid.columns
        guard model.days.count >= start + CalendarGrid.columns else { return [] }
        return Array(model.days[start ..< start + CalendarGrid.columns])
    }

    private func weekNumber(_ row: Int) -> String {
        let numbers = model.weekNumbers
        return row < numbers.count ? String(numbers[row]) : ""
    }

    private func dayCell(_ day: CalendarDay) -> some View {
        CalendarDayButton(
            day: day,
            cell: cell,
            isSelected: day.date == model.selectedDay,
            hasEvents: model.daysWithEvents.contains(day.date),
            accessibilityLabel: model.accessibilityLabel(for: day, hasEvents: model.daysWithEvents.contains(day.date)),
            action: { model.selectAndFollow(day) }
        )
    }
}

private struct CalendarPagerButton: View {
    let symbol: String
    let size: CGFloat
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 18, height: 16)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isHovered ? Color.primary.opacity(0.1) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct CalendarDayButton: View {
    let day: CalendarDay
    let cell: CGSize
    let isSelected: Bool
    let hasEvents: Bool
    let accessibilityLabel: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(day.isToday ? Color.accentColor : (isHovered ? Color.primary.opacity(0.08) : .clear))
                    .padding(1.5)
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .padding(1.5)
                    .opacity(isSelected && !day.isToday ? 1 : 0)
                Text("\(day.day)")
                    .font(.system(size: 12, weight: day.isToday ? .semibold : .regular))
                    .foregroundStyle(foreground)
                // The event marker hangs below the number rather than displacing
                // it, so rows with and without events line up.
                Circle()
                    .fill(day.isToday ? Color.white : Color.accentColor)
                    .frame(width: 3, height: 3)
                    .offset(y: cell.height / 2 - 4.5)
                    .opacity(hasEvents ? 1 : 0)
            }
            .frame(width: cell.width, height: cell.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var foreground: Color {
        if day.isToday { return .white }
        return day.isInMonth ? .primary : .secondary.opacity(0.55)
    }
}
