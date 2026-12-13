import SwiftUI

// MARK: - World Clock & Selectable City Weather Card

private final class WorldClockUIState: ObservableObject {
    @Published var searchCountry: WorldCountry? = nil
    @Published var showPlanner: Bool = false
    @Published var plannerOffsetHours: Double = 0.0
    @Published var converterDate: Date = Date()
}

struct WorldClockWeatherCard: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var status: WorldStatusController
    @StateObject private var ui = WorldClockUIState()

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let now = context.date

            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack(spacing: 10) {
                    Label(
                        l10n.t("ساعت و آب‌وهوای ایران / کانادا", "Iran & Canada — Time & Weather"),
                        systemImage: "clock.badge.checkmark"
                    )
                    .font(.headline)

                    Text(timeDiffBadge(at: now))
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundColor(.accentColor)
                        .clipShape(Capsule())

                    Spacer()

                    if let updated = status.lastWeatherUpdate {
                        Text("\(l10n.t("بروزرسانی:", "Updated:")) \(updated, style: .time)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }

                    Button {
                        Task { await status.refreshWeather() }
                    } label: {
                        if status.isLoadingWeather {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("بروزرسانی آب‌وهوا", "Refresh Weather"))
                }

                // Side-by-side Iran & Canada Panels
                HStack(alignment: .top, spacing: 14) {
                    WorldCountryPanel(
                        country: .iran,
                        cities: status.availableIranCities,
                        selectedCityID: $status.selectedIranCityID,
                        selectedCity: status.selectedIranCity,
                        weather: status.iranWeather,
                        isLoading: status.isLoadingIran,
                        error: status.iranError,
                        l10n: l10n,
                        isPersian: coordinator.settings.language == .persian,
                        now: now,
                        onAddCity: { ui.searchCountry = .iran },
                        onRemoveCustom: { status.removeCustomCity(id: $0) }
                    )

                    WorldCountryPanel(
                        country: .canada,
                        cities: status.availableCanadaCities,
                        selectedCityID: $status.selectedCanadaCityID,
                        selectedCity: status.selectedCanadaCity,
                        weather: status.canadaWeather,
                        isLoading: status.isLoadingCanada,
                        error: status.canadaError,
                        l10n: l10n,
                        isPersian: coordinator.settings.language == .persian,
                        now: now,
                        onAddCity: { ui.searchCountry = .canada },
                        onRemoveCustom: { status.removeCustomCity(id: $0) }
                    )
                }

                // Expandable Meeting Time Planner & Jalali <-> Gregorian Converter
                Divider()
                HStack {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            ui.showPlanner.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar.badge.clock")
                            Text(l10n.t("برنامه‌ریز ساعت تماس و مبدل تاریخ (شمسی ↔ میلادی)", "Meeting Time Planner & Date Converter (Jalali ↔ Gregorian)"))
                                .font(.caption.weight(.semibold))
                            Image(systemName: ui.showPlanner ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                        }
                        .foregroundColor(.accentColor)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }

                if ui.showPlanner {
                    VStack(alignment: .leading, spacing: 10) {
                        let planned = now.addingTimeInterval(ui.plannerOffsetHours * 3600.0)
                        HStack(spacing: 10) {
                            Text(l10n.t("تغییر ساعت:", "Offset:"))
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                            Slider(value: $ui.plannerOffsetHours, in: -12...12, step: 0.5)
                                .frame(maxWidth: 240)
                            Text(String(format: "%+.1fh", ui.plannerOffsetHours))
                                .font(.system(.caption, design: .monospaced).bold())
                                .frame(width: 48, alignment: .leading)
                            if ui.plannerOffsetHours != 0 {
                                Button(l10n.t("اکنون", "Now")) {
                                    ui.plannerOffsetHours = 0
                                }
                                .controlSize(.mini)
                            }
                            Spacer()
                            HStack(spacing: 10) {
                                Text("🇮🇷 \(formattedHM(planned, tz: status.selectedIranCity.timeZone))")
                                    .font(.system(.subheadline, design: .monospaced).bold())
                                Text("↔")
                                    .foregroundColor(.secondary)
                                Text("🇨🇦 \(formattedHM(planned, tz: status.selectedCanadaCity.timeZone))")
                                    .font(.system(.subheadline, design: .monospaced).bold())
                            }
                            .environment(\.layoutDirection, .leftToRight)
                        }

                        Divider()

                        HStack(spacing: 14) {
                            DatePicker("", selection: $ui.converterDate, displayedComponents: .date)
                                .datePickerStyle(.compact)
                                .labelsHidden()

                            Label(formattedFullJalali(ui.converterDate), systemImage: "sun.max")
                                .font(.caption.weight(.medium))

                            Text("•")
                                .foregroundColor(.secondary)

                            Label(formattedFullGregorian(ui.converterDate), systemImage: "calendar")
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)

                            Spacer()
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
                }
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(12)
        }
        .sheet(item: $ui.searchCountry) { country in
            WorldCitySearchSheet(coordinator: coordinator, status: status, targetCountry: country)
        }
    }

    private func timeDiffBadge(at date: Date) -> String {
        let ir = status.selectedIranCity.timeZone.secondsFromGMT(for: date)
        let ca = status.selectedCanadaCity.timeZone.secondsFromGMT(for: date)
        let diff = ir - ca
        let absMin = abs(diff) / 60
        let h = absMin / 60
        let m = absMin % 60
        let sign = diff >= 0 ? "+" : "-"
        if coordinator.settings.language == .persian {
            return m == 0
                ? "اختلاف \(sign)\(h) ساعت با \(status.selectedCanadaCity.name)"
                : "اختلاف \(sign)\(h):\(String(format: "%02d", m)) با \(status.selectedCanadaCity.name)"
        } else {
            return m == 0
                ? "Iran \(sign)\(h)h vs \(status.selectedCanadaCity.name)"
                : "Iran \(sign)\(h)h \(m)m vs \(status.selectedCanadaCity.name)"
        }
    }

    private func formattedHM(_ date: Date, tz: TimeZone) -> String {
        let df = DateFormatter()
        df.timeZone = tz
        df.dateFormat = "HH:mm (EEE)"
        return df.string(from: date)
    }

    private func formattedFullJalali(_ date: Date) -> String {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .persian)
        df.timeZone = status.selectedIranCity.timeZone
        df.locale = Locale(identifier: coordinator.settings.language == .persian ? "fa_IR" : "en_US")
        df.dateFormat = "EEEE d MMMM yyyy (yyyy/MM/dd)"
        return df.string(from: date)
    }

    private func formattedFullGregorian(_ date: Date) -> String {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.timeZone = status.selectedCanadaCity.timeZone
        df.dateFormat = "EEEE, MMM d, yyyy"
        return df.string(from: date)
    }
}

private final class WorldCountryPanelUI: ObservableObject {
    @Published var showForecast: Bool = false
}

private struct WorldCountryPanel: View {
    let country: WorldCountry
    let cities: [SelectableCity]
    @Binding var selectedCityID: String
    let selectedCity: SelectableCity
    let weather: WorldWeatherSnapshot?
    let isLoading: Bool
    let error: String?
    let l10n: L10n
    let isPersian: Bool
    let now: Date
    let onAddCity: () -> Void
    let onRemoveCustom: (String) -> Void

    @StateObject private var ui = WorldCountryPanelUI()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Country & City Picker
            HStack(spacing: 6) {
                Text(country.flag).font(.title3)
                Text(country.displayName(l10n: l10n)).font(.subheadline.bold())
                Spacer()
                Picker("", selection: $selectedCityID) {
                    ForEach(cities) { city in
                        Text(city.isCustom ? "★ \(city.name)" : city.name).tag(city.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 145)

                Button(action: onAddCity) {
                    Image(systemName: "plus.circle")
                        .foregroundColor(.accentColor)
                }
                .buttonStyle(.borderless)
                .help(l10n.t("جستجو و افزودن شهر دلخواه", "Search & Add Custom City"))

                if selectedCity.isCustom {
                    Button {
                        onRemoveCustom(selectedCity.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundColor(.red.opacity(0.8))
                    }
                    .buttonStyle(.borderless)
                }
            }

            // Live Clock + Date
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(formattedTime(now, tz: selectedCity.timeZone))
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                    .environment(\.layoutDirection, .leftToRight)
                    .textSelection(.enabled)

                VStack(alignment: .leading, spacing: 2) {
                    if country == .iran {
                        Text(formattedJalali(now, tz: selectedCity.timeZone))
                            .font(.caption.weight(.medium))
                        Text("\(formattedGregorian(now, tz: selectedCity.timeZone)) • \(selectedCity.timeZone.abbreviation(for: now) ?? "IRST")")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else {
                        Text(formattedGregorian(now, tz: selectedCity.timeZone))
                            .font(.caption.weight(.medium))
                        Text(selectedCity.timeZone.abbreviation(for: now) ?? selectedCity.timeZoneIdentifier)
                            .font(.caption2.bold())
                            .foregroundColor(.secondary)
                    }
                }
            }

            Divider()

            // Weather
            if let weather = weather, weather.cityID == selectedCity.id {
                HStack(spacing: 12) {
                    Image(systemName: weather.sfSymbol)
                        .font(.system(size: 26))
                        .foregroundColor(weather.symbolColor)
                        .frame(width: 34)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(weather.formattedTemp)
                                .font(.title3.bold())
                                .environment(\.layoutDirection, .leftToRight)
                            Text(weather.conditionText(l10n: l10n))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        HStack(spacing: 10) {
                            Label("\(l10n.t("احساسی", "Feels")) \(weather.formattedFeelsLike)", systemImage: "thermometer.medium")
                            Label("\(weather.humidityPercent)%", systemImage: "humidity")
                            Label(weather.formattedWind, systemImage: "wind")
                        }
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                if !weather.forecast.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            ui.showForecast.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(l10n.t("پیش‌بینی ۵ روزه", "5-Day Forecast"))
                                .font(.caption2.weight(.semibold))
                            Image(systemName: ui.showForecast ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                        }
                        .foregroundColor(.accentColor)
                    }
                    .buttonStyle(.plain)

                    if ui.showForecast {
                        HStack(spacing: 6) {
                            ForEach(weather.forecast) { day in
                                VStack(spacing: 3) {
                                    Text(shortWeekday(day.date, tz: selectedCity.timeZone))
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                    Image(systemName: day.sfSymbol)
                                        .font(.caption)
                                        .foregroundColor(day.symbolColor)
                                    Text("\(Int(day.maxTempC.rounded()))°")
                                        .font(.caption2.bold())
                                    Text("\(Int(day.minTempC.rounded()))°")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                            }
                        }
                    }
                }
            } else if isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(l10n.t("در حال دریافت آب‌وهوا...", "Loading weather..."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(height: 36)
            } else if let error = error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
                    .frame(height: 36)
            } else {
                Text(l10n.t("آب‌وهوا بارگذاری نشده", "Weather not loaded"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(height: 36)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.18), lineWidth: 1))
    }

    private func formattedTime(_ date: Date, tz: TimeZone) -> String {
        let df = DateFormatter()
        df.timeZone = tz
        df.dateFormat = "HH:mm:ss"
        return df.string(from: date)
    }

    private func formattedGregorian(_ date: Date, tz: TimeZone) -> String {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.timeZone = tz
        df.dateFormat = "EEE, MMM d"
        return df.string(from: date)
    }

    private func formattedJalali(_ date: Date, tz: TimeZone) -> String {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .persian)
        df.timeZone = tz
        df.locale = Locale(identifier: isPersian ? "fa_IR" : "en_US")
        df.dateFormat = isPersian ? "EEEE d MMMM yyyy" : "d MMMM yyyy"
        return df.string(from: date)
    }

    private func shortWeekday(_ date: Date, tz: TimeZone) -> String {
        let df = DateFormatter()
        df.timeZone = tz
        df.locale = Locale(identifier: isPersian ? "fa_IR" : "en_US")
        df.dateFormat = "EEE"
        return df.string(from: date)
    }
}

// MARK: - City Search Sheet

private final class WorldCitySearchUI: ObservableObject {
    @Published var query: String = ""
    @Published var results: [WorldGeocodingResult] = []
    @Published var isSearching: Bool = false
    @Published var hasSearched: Bool = false
}

struct WorldCitySearchSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var status: WorldStatusController
    let targetCountry: WorldCountry
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ui = WorldCitySearchUI()

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(l10n.t("افزودن شهر دلخواه به \(targetCountry.displayName(l10n: l10n))", "Add City to \(targetCountry.rawValue) List"))
                    .font(.headline)
                Spacer()
                Button(l10n.t("بستن", "Close")) { dismiss() }
                    .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                TextField(l10n.t("نام شهر به انگلیسی (مثلاً Sari یا Kelowna)...", "City name (e.g. Sari, Kelowna, London)..."), text: $ui.query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { runSearch() }

                Button {
                    runSearch()
                } label: {
                    if ui.isSearching {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(l10n.t("جستجو", "Search"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(ui.query.trimmingCharacters(in: .whitespaces).count < 2 || ui.isSearching)
            }

            if ui.results.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "magnifyingglass").font(.title2).foregroundColor(.secondary)
                    Text(ui.hasSearched ? l10n.t("شهری یافت نشد.", "No matching cities found.") : l10n.t("نام شهر مورد نظر را جستجو کنید.", "Search any city worldwide."))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                List(ui.results) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.body.weight(.semibold))
                            Text("\(item.subtitle) • \(item.timeZoneIdentifier)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(l10n.t("افزودن", "Add")) {
                            status.addCustomCity(from: item, for: targetCountry)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .frame(minHeight: 200)
            }
        }
        .padding(16)
        .frame(width: 460, height: 360)
        .environment(\.layoutDirection, coordinator.settings.language.isRTL ? .rightToLeft : .leftToRight)
    }

    private func runSearch() {
        let q = ui.query
        ui.isSearching = true
        ui.hasSearched = true
        Task {
            let found = await WorldStatusController.searchCities(query: q)
            await MainActor.run {
                ui.results = found
                ui.isSearching = false
            }
        }
    }
}

// MARK: - Live Exchange Rates, Converter & Quick DNS Switcher Card

private enum QuickConvUnit: String, CaseIterable, Identifiable {
    case cad = "CAD"
    case usd = "USD"
    case toman = "Toman"
    var id: String { rawValue }
}

private final class CurrencyConvUI: ObservableObject {
    @Published var amountText: String = "100"
    @Published var unit: QuickConvUnit = .cad
}

struct CurrencyAndQuickDNSCard: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var status: WorldStatusController
    @StateObject private var conv = CurrencyConvUI()

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    l10n.t("نرخ لحظه‌ای ارز و تغییر سریع DNS", "Live Exchange Rates & Quick DNS Switcher"),
                    systemImage: "dollarsign.arrow.circlepath"
                )
                .font(.headline)

                Spacer()

                if let c = status.currency {
                    Text("\(l10n.t("بروزرسانی:", "Updated:")) \(c.fetchedAt, style: .time)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                Button {
                    Task { await status.refreshCurrency() }
                } label: {
                    if status.isLoadingCurrency {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
            }

            if let rates = status.currency {
                HStack(spacing: 10) {
                    rateTile(title: "🇺🇸 USD → 🇨🇦 CAD", value: String(format: "%.4f CAD", rates.usdToCad), sub: String(format: "1 CAD = %.4f USD", rates.cadToUsd))
                    if let cadT = rates.cadToToman {
                        rateTile(title: l10n.t("🇨🇦 دلار کانادا", "🇨🇦 CAD → Toman"), value: formatNum(cadT), sub: l10n.t("تومان", "Toman"))
                    }
                    if let usdT = rates.usdToToman {
                        rateTile(title: l10n.t("🇺🇸 دلار / تتر", "🇺🇸 USD / USDT"), value: formatNum(usdT), sub: l10n.t("تومان", "Toman"))
                    }
                    if let btc = rates.btcUsd {
                        rateTile(title: "₿ BTC / USD", value: "$\(formatNum(btc))", sub: "Coinbase")
                    }
                }

                // Inline Quick Currency Converter
                HStack(spacing: 8) {
                    Image(systemName: "arrow.left.arrow.right.circle.fill").foregroundColor(.accentColor)
                    Text(l10n.t("تبدیل سریع:", "Convert:"))
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    TextField("100", text: $conv.amountText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 84)
                        .font(.system(.caption, design: .monospaced))
                    Picker("", selection: $conv.unit) {
                        ForEach(QuickConvUnit.allCases) { u in Text(u.rawValue).tag(u) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 80)
                    Text("=").foregroundColor(.secondary)
                    Text(convertText(rates: rates))
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .environment(\.layoutDirection, .leftToRight)
                        .textSelection(.enabled)
                        .lineLimit(1)
                    Spacer()
                }
            } else if status.isLoadingCurrency {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(l10n.t("در حال دریافت نرخ ارز...", "Loading rates...")).font(.caption).foregroundColor(.secondary)
                }
            } else {
                Text(status.currencyError ?? l10n.t("نرخ ارز در دسترس نیست", "Rates unavailable"))
                    .font(.caption)
                    .foregroundColor(.orange)
            }

            Divider()

            // One-Click DNS Switcher Row
            HStack(spacing: 8) {
                Label(l10n.t("تغییر سریع DNS:", "Quick DNS:"), systemImage: "server.rack")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)

                ForEach(QuickDNSPreset.allCases) { preset in
                    Button(preset.title) {
                        Task { await status.applyDNSPreset(preset) }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(status.activeDNSPreset == preset ? .green : .secondary.opacity(0.45))
                    .disabled(status.isApplyingDNS)
                }

                if status.isApplyingDNS {
                    ProgressView().controlSize(.small)
                }

                Spacer()

                if let msg = status.lastDNSMessage {
                    Text(msg)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(12)
    }

    private func rateTile(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2.bold()).foregroundColor(.secondary).lineLimit(1)
            Text(value).font(.system(.subheadline, design: .monospaced).bold()).environment(\.layoutDirection, .leftToRight)
            Text(sub).font(.caption2).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
    }

    private func formatNum(_ val: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: val.rounded())) ?? "\(Int(val.rounded()))"
    }

    private func convertText(rates: WorldCurrencySnapshot) -> String {
        let clean = conv.amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard let amt = Double(clean), amt >= 0 else { return "—" }
        let usd: Double
        switch conv.unit {
        case .usd: usd = amt
        case .cad: usd = amt * rates.cadToUsd
        case .toman:
            guard let t = rates.usdToToman, t > 0 else { return "—" }
            usd = amt / t
        }
        let cad = usd * rates.usdToCad
        var out: [String] = []
        if conv.unit != .cad { out.append(String(format: "%.2f CAD", cad)) }
        if conv.unit != .usd { out.append(String(format: "%.2f USD", usd)) }
        if conv.unit != .toman, let t = rates.usdToToman {
            out.append("\(formatNum(usd * t)) \(l10n.t("تومان", "Toman"))")
        }
        return out.joined(separator: "  •  ")
    }
}

// MARK: - Compact Menu Bar Iran/Canada Row

struct CompactWorldStatusView: View {
    @ObservedObject var status: WorldStatusController

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30.0)) { context in
            let now = context.date
            VStack(spacing: 5) {
                row(flag: "🇮🇷", city: status.selectedIranCity.name, time: shortHM(now, tz: status.selectedIranCity.timeZone), weather: status.iranWeather, cityID: status.selectedIranCity.id)
                row(flag: "🇨🇦", city: status.selectedCanadaCity.name, time: shortHM(now, tz: status.selectedCanadaCity.timeZone), weather: status.canadaWeather, cityID: status.selectedCanadaCity.id)
            }
            .padding(8)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(8)
        }
    }

    private func row(flag: String, city: String, time: String, weather: WorldWeatherSnapshot?, cityID: String) -> some View {
        HStack(spacing: 6) {
            Text(flag).font(.caption)
            Text(city).font(.caption).foregroundColor(.secondary).lineLimit(1)
            Spacer()
            Text(time).font(.system(.caption, design: .monospaced).weight(.semibold)).environment(\.layoutDirection, .leftToRight)
            if let w = weather, w.cityID == cityID {
                Image(systemName: w.sfSymbol).font(.caption).foregroundColor(w.symbolColor)
                Text(w.formattedTemp).font(.system(.caption, design: .monospaced)).foregroundColor(.secondary).environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    private func shortHM(_ date: Date, tz: TimeZone) -> String {
        let df = DateFormatter()
        df.timeZone = tz
        df.dateFormat = "HH:mm"
        return df.string(from: date)
    }
}
