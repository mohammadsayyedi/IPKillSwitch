import SwiftUI

private final class WorldClockCardViewModel: ObservableObject {
    @Published var searchSheetCountry: WeatherCountry? = nil
    @Published var showPlanner: Bool = false
    @Published var plannerOffsetHours: Double = 0.0 // -12...+12 hours from now
    @Published var converterDate: Date = Date()
}

struct WorldClockWeatherCard: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = WorldClockCardViewModel()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let now = context.date
            let lang = appState.language

            VStack(alignment: .leading, spacing: 14) {
                // Card Header
                HStack(spacing: 10) {
                    Label(
                        L10n.t("Iran & Canada — Time & Weather", "ایران و کانادا — ساعت و آب‌وهوا", lang),
                        systemImage: "clock.badge.checkmark"
                    )
                    .font(.headline)

                    Text(timeDifferenceLabel(at: now, lang: lang))
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundColor(.accentColor)
                        .clipShape(Capsule())

                    Spacer()

                    if let updated = appState.lastWeatherUpdate {
                        Text("\(L10n.t("Updated:", "بروزرسانی:", lang)) \(updated, style: .time)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }

                    Button {
                        Task { await appState.refreshWeather() }
                    } label: {
                        if appState.isLoadingWeather {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.t("Refresh Weather", "بروزرسانی آب‌وهوا", lang))
                }

                // Side-by-side Iran & Canada Panels
                HStack(alignment: .top, spacing: 16) {
                    CountryClockWeatherPanel(
                        country: .iran,
                        cities: appState.availableIranCities,
                        selectedCityID: $appState.selectedIranCityID,
                        selectedCity: appState.selectedIranCity,
                        weather: appState.iranWeather,
                        isLoading: appState.isLoadingIranWeather,
                        error: appState.iranWeatherError,
                        killSwitchActive: appState.killSwitchActive,
                        language: lang,
                        now: now,
                        onAddCity: { vm.searchSheetCountry = .iran },
                        onRemoveCustomCity: { id in appState.removeCustomCity(id: id) }
                    )

                    CountryClockWeatherPanel(
                        country: .canada,
                        cities: appState.availableCanadaCities,
                        selectedCityID: $appState.selectedCanadaCityID,
                        selectedCity: appState.selectedCanadaCity,
                        weather: appState.canadaWeather,
                        isLoading: appState.isLoadingCanadaWeather,
                        error: appState.canadaWeatherError,
                        killSwitchActive: appState.killSwitchActive,
                        language: lang,
                        now: now,
                        onAddCity: { vm.searchSheetCountry = .canada },
                        onRemoveCustomCity: { id in appState.removeCustomCity(id: id) }
                    )
                }

                // Expandable Meeting Time Slider & Jalali/Gregorian Converter
                Divider()
                HStack {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            vm.showPlanner.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar.badge.clock")
                            Text(L10n.t("Meeting Time Planner & Date Converter (Jalali ↔ Gregorian)", "برنامه‌ریز ساعت تماس و مبدل تاریخ (شمسی ↔ میلادی)", lang))
                                .font(.caption.weight(.semibold))
                            Image(systemName: vm.showPlanner ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                        }
                        .foregroundColor(.accentColor)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }

                if vm.showPlanner {
                    VStack(alignment: .leading, spacing: 12) {
                        // 24h Meeting Slider
                        let plannedDate = now.addingTimeInterval(vm.plannerOffsetHours * 3600.0)
                        HStack(spacing: 12) {
                            Text(L10n.t("Time Offset:", "تغییر ساعت:", lang))
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                            Slider(value: $vm.plannerOffsetHours, in: -12...12, step: 0.5)
                                .frame(maxWidth: 260)
                            Text(String(format: "%+.1fh", vm.plannerOffsetHours))
                                .font(.system(.caption, design: .monospaced).bold())
                                .frame(width: 52, alignment: .leading)
                            if vm.plannerOffsetHours != 0 {
                                Button(L10n.t("Now", "اکنون", lang)) {
                                    vm.plannerOffsetHours = 0
                                }
                                .controlSize(.mini)
                            }
                            Spacer()
                            HStack(spacing: 12) {
                                Text("🇮🇷 \(formattedHM(plannedDate, timeZone: appState.selectedIranCity.timeZone))")
                                    .font(.system(.subheadline, design: .monospaced).bold())
                                Text("↔")
                                    .foregroundColor(.secondary)
                                Text("🇨🇦 \(formattedHM(plannedDate, timeZone: appState.selectedCanadaCity.timeZone))")
                                    .font(.system(.subheadline, design: .monospaced).bold())
                            }
                        }

                        Divider()

                        // Jalali <-> Gregorian Date Converter
                        HStack(spacing: 16) {
                            DatePicker(
                                L10n.t("Pick Date:", "انتخاب تاریخ:", lang),
                                selection: $vm.converterDate,
                                displayedComponents: .date
                            )
                            .datePickerStyle(.compact)
                            .labelsHidden()

                            HStack(spacing: 12) {
                                Label(
                                    formattedFullJalali(vm.converterDate, lang: lang),
                                    systemImage: "sun.max"
                                )
                                .font(.caption.weight(.medium))

                                Text("•")
                                    .foregroundColor(.secondary)

                                Label(
                                    formattedFullGregorian(vm.converterDate),
                                    systemImage: "calendar"
                                )
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        }
        .sheet(item: $vm.searchSheetCountry) { country in
            CitySearchSheet(targetCountry: country)
                .environmentObject(appState)
        }
    }

    private func formattedHM(_ date: Date, timeZone: TimeZone) -> String {
        let df = DateFormatter()
        df.timeZone = timeZone
        df.dateFormat = "HH:mm (EEE)"
        return df.string(from: date)
    }

    private func formattedFullJalali(_ date: Date, lang: AppLanguage) -> String {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .persian)
        df.timeZone = appState.selectedIranCity.timeZone
        df.locale = Locale(identifier: lang == .persian ? "fa_IR" : "en_US")
        df.dateFormat = lang == .persian ? "EEEE d MMMM yyyy (yyyy/MM/dd)" : "d MMMM yyyy (yyyy/MM/dd)"
        return df.string(from: date)
    }

    private func formattedFullGregorian(_ date: Date) -> String {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.timeZone = appState.selectedCanadaCity.timeZone
        df.dateFormat = "EEEE, MMM d, yyyy"
        return df.string(from: date)
    }

    private func timeDifferenceLabel(at date: Date, lang: AppLanguage) -> String {
        let iranOffset = appState.selectedIranCity.timeZone.secondsFromGMT(for: date)
        let canadaOffset = appState.selectedCanadaCity.timeZone.secondsFromGMT(for: date)
        let diffSeconds = iranOffset - canadaOffset
        let absMinutes = abs(diffSeconds) / 60
        let hours = absMinutes / 60
        let minutes = absMinutes % 60
        let sign = diffSeconds >= 0 ? "+" : "-"
        if lang == .persian {
            if minutes == 0 {
                return "اختلاف: \(sign)\(hours) ساعت با \(appState.selectedCanadaCity.name)"
            } else {
                return "اختلاف: \(sign)\(hours) ساعت و \(minutes) دقیقه با \(appState.selectedCanadaCity.name)"
            }
        } else {
            if minutes == 0 {
                return "Iran \(sign)\(hours)h vs \(appState.selectedCanadaCity.name)"
            } else {
                return "Iran \(sign)\(hours)h \(minutes)m vs \(appState.selectedCanadaCity.name)"
            }
        }
    }
}

private final class CountryPanelViewModel: ObservableObject {
    @Published var showForecast: Bool = false
}

private struct CountryClockWeatherPanel: View {
    let country: WeatherCountry
    let cities: [WeatherCity]
    @Binding var selectedCityID: String
    let selectedCity: WeatherCity
    let weather: CityWeatherInfo?
    let isLoading: Bool
    let error: String?
    let killSwitchActive: Bool
    let language: AppLanguage
    let now: Date
    let onAddCity: () -> Void
    let onRemoveCustomCity: (String) -> Void

    @StateObject private var vm = CountryPanelViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Country header & City Picker + Add City button
            HStack(spacing: 6) {
                Text(country.flag)
                    .font(.title3)
                Text(L10n.countryName(country, language))
                    .font(.subheadline.bold())
                Spacer()
                Picker("City", selection: $selectedCityID) {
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
                .help(L10n.t("Search & Add Custom City", "جستجو و افزودن شهر دلخواه", language))

                if selectedCity.isCustom {
                    Button {
                        onRemoveCustomCity(selectedCity.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundColor(.red.opacity(0.8))
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.t("Remove Custom City", "حذف شهر دلخواه", language))
                }
            }

            // Live Clock Row + Jalali (for Iran) / Gregorian (for Canada) Date
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Self.formattedTime(now, timeZone: selectedCity.timeZone))
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .textSelection(.enabled)

                VStack(alignment: .leading, spacing: 2) {
                    if country == .iran {
                        Text(Self.formattedJalaliDate(now, timeZone: selectedCity.timeZone, lang: language))
                            .font(.caption.weight(.medium))
                            .foregroundColor(.primary)
                        HStack(spacing: 4) {
                            Text(Self.formattedGregorianDate(now, timeZone: selectedCity.timeZone))
                            Text("•")
                            Text(selectedCity.timeZone.abbreviation(for: now) ?? "IRST")
                                .fontWeight(.semibold)
                        }
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    } else {
                        Text(Self.formattedGregorianDate(now, timeZone: selectedCity.timeZone))
                            .font(.caption.weight(.medium))
                            .foregroundColor(.primary)
                        Text(selectedCity.timeZone.abbreviation(for: now) ?? selectedCity.timeZoneIdentifier)
                            .font(.caption2.bold())
                            .foregroundColor(.secondary)
                    }
                }
            }

            Divider()

            // Current Weather Section
            if let weather = weather, weather.cityID == selectedCity.id {
                HStack(spacing: 12) {
                    Image(systemName: weather.sfSymbol)
                        .font(.system(size: 28))
                        .foregroundColor(weather.symbolColor)
                        .frame(width: 36)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(weather.formattedTemperature)
                                .font(.title3.bold())
                            Text(weather.conditionDescription(lang: language))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 10) {
                            Label(
                                "\(L10n.t("Feels", "احساسی", language)) \(weather.formattedFeelsLike)",
                                systemImage: "thermometer.medium"
                            )
                            Label("\(weather.humidityPercent)%", systemImage: "humidity")
                            Label(weather.formattedWind, systemImage: "wind")
                        }
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    }

                    Spacer(minLength: 0)
                }

                // 5-Day Forecast Toggle & Strip
                if !weather.forecast.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            vm.showForecast.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(L10n.t("5-Day Forecast", "پیش‌بینی ۵ روزه", language))
                                .font(.caption2.weight(.semibold))
                            Image(systemName: vm.showForecast ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                        }
                        .foregroundColor(.accentColor)
                    }
                    .buttonStyle(.plain)

                    if vm.showForecast {
                        HStack(spacing: 6) {
                            ForEach(weather.forecast) { day in
                                VStack(spacing: 4) {
                                    Text(Self.shortWeekday(day.date, timeZone: selectedCity.timeZone, lang: language))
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
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                            }
                        }
                    }
                }
            } else if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.t("Loading weather for \(selectedCity.name)...", "در حال دریافت آب‌وهوای \(selectedCity.name)...", language))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(height: 38)
            } else if let error = error {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.orange)
                }
                .frame(height: 38)
            } else {
                Text(
                    killSwitchActive
                        ? L10n.t("Offline (Kill Switch Active)", "آفلاین (Kill Switch فعال)", language)
                        : L10n.t("Weather not loaded", "آب‌وهوا بارگذاری نشده", language)
                )
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(height: 38)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.18), lineWidth: 1))
    }

    static func formattedTime(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    static func formattedGregorianDate(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: date)
    }

    static func formattedJalaliDate(_ date: Date, timeZone: TimeZone, lang: AppLanguage) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .persian)
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: lang == .persian ? "fa_IR" : "en_US")
        formatter.dateFormat = lang == .persian ? "EEEE d MMMM yyyy" : "d MMMM yyyy"
        return formatter.string(from: date)
    }

    static func shortWeekday(_ date: Date, timeZone: TimeZone, lang: AppLanguage) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: lang == .persian ? "fa_IR" : "en_US")
        formatter.dateFormat = "EEE"
        return formatter.string(from: date)
    }
}

private final class CitySearchViewModel: ObservableObject {
    @Published var query: String = ""
    @Published var results: [GeocodingCityResult] = []
    @Published var isSearching: Bool = false
    @Published var hasSearched: Bool = false
}

/// Sheet to search any city via Open-Meteo Geocoding API and add it to the Iran or Canada selector.
struct CitySearchSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let targetCountry: WeatherCountry

    @StateObject private var vm = CitySearchViewModel()

    var body: some View {
        let lang = appState.language
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(
                    L10n.t(
                        "Add City to \(targetCountry.rawValue) List",
                        "افزودن شهر دلخواه به لیست \(L10n.countryName(targetCountry, lang))",
                        lang
                    )
                )
                .font(.headline)
                Spacer()
                Button(L10n.t("Close", "بستن", lang)) {
                    dismiss()
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                TextField(
                    L10n.t("Search city name (e.g. Sari, Kelowna, London)...", "نام شهر را به انگلیسی جستجو کنید (مثلاً Sari یا Kelowna)...", lang),
                    text: $vm.query
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit { performSearch() }

                Button {
                    performSearch()
                } label: {
                    if vm.isSearching {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(L10n.t("Search", "جستجو", lang))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.query.trimmingCharacters(in: .whitespaces).count < 2 || vm.isSearching)
            }

            if vm.results.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundColor(.secondary)
                    Text(
                        vm.hasSearched
                            ? L10n.t("No matching cities found.", "شهری با این نام پیدا نشد.", lang)
                            : L10n.t("Type a city name to search worldwide.", "نام شهر مورد نظر را وارد کرده و جستجو کنید.", lang)
                    )
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                List(vm.results) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.body.weight(.semibold))
                            Text("\(item.subtitle) • \(item.timeZoneIdentifier)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(L10n.t("Add", "افزودن", lang)) {
                            appState.addCustomCity(from: item, targetCountry: targetCountry)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
                .frame(minHeight: 200)
            }
        }
        .padding(18)
        .frame(width: 460, height: 360)
        .environment(\.layoutDirection, lang.layoutDirection)
    }

    private func performSearch() {
        let q = vm.query
        vm.isSearching = true
        vm.hasSearched = true
        Task {
            let found = await WeatherService.searchCities(query: q)
            await MainActor.run {
                vm.results = found
                vm.isSearching = false
            }
        }
    }
}

/// Compact two-line Iran & Canada time + weather widget for the sidebar Status Footer and Menu Bar popover.
struct CompactClockWeatherView: View {
    @EnvironmentObject var appState: AppState
    var showCityName: Bool = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30.0)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 5) {
                compactRow(
                    flag: WeatherCountry.iran.flag,
                    label: showCityName ? appState.selectedIranCity.name : L10n.countryName(.iran, appState.language),
                    time: formattedShortTime(now, timeZone: appState.selectedIranCity.timeZone),
                    weather: appState.iranWeather,
                    cityID: appState.selectedIranCity.id
                )
                compactRow(
                    flag: WeatherCountry.canada.flag,
                    label: showCityName ? appState.selectedCanadaCity.name : L10n.countryName(.canada, appState.language),
                    time: formattedShortTime(now, timeZone: appState.selectedCanadaCity.timeZone),
                    weather: appState.canadaWeather,
                    cityID: appState.selectedCanadaCity.id
                )
            }
        }
    }

    private func compactRow(flag: String, label: String, time: String, weather: CityWeatherInfo?, cityID: String) -> some View {
        HStack(spacing: 5) {
            Text(flag)
                .font(.caption)
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(time)
                .font(.system(.caption2, design: .monospaced).weight(.semibold))
            if let weather = weather, weather.cityID == cityID {
                Image(systemName: weather.sfSymbol)
                    .font(.caption2)
                    .foregroundColor(weather.symbolColor)
                Text(weather.formattedTemperature)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
            }
        }
    }

    private func formattedShortTime(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
