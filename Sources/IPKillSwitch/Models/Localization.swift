import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case persian = "fa"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .english: return "English"
        case .persian: return "فارسی"
        }
    }

    var shortCode: String {
        switch self {
        case .english: return "EN"
        case .persian: return "فا"
        }
    }

    var layoutDirection: LayoutDirection {
        self == .persian ? .rightToLeft : .leftToRight
    }
}

enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case iconOnly = "iconOnly"
    case speed = "speed"
    case iranCanadaTime = "iranCanadaTime"
    case weather = "weather"

    var id: String { rawValue }

    func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.iconOnly, .english): return "Icon Only"
        case (.iconOnly, .persian): return "فقط آیکون"
        case (.speed, .english): return "Live Speed"
        case (.speed, .persian): return "سرعت لحظه‌ای"
        case (.iranCanadaTime, .english): return "Iran / Canada Time"
        case (.iranCanadaTime, .persian): return "ساعت ایران / کانادا"
        case (.weather, .english): return "Cities Weather"
        case (.weather, .persian): return "دمای شهرها"
        }
    }
}

enum L10n {
    static func t(_ en: String, _ fa: String, _ lang: AppLanguage) -> String {
        lang == .persian ? fa : en
    }

    static func tabTitle(_ tab: AppTab, _ lang: AppLanguage) -> String {
        switch (tab, lang) {
        case (.killSwitch, .english): return "Kill Switch"
        case (.killSwitch, .persian): return "وضعیت و Kill Switch"
        case (.threatMonitor, .english): return "Threat Monitor"
        case (.threatMonitor, .persian): return "مانیتور تهدیدها"
        case (.rules, .english): return "Rules & Blocklist"
        case (.rules, .persian): return "قوانین و مسدودسازی"
        case (.tools, .english): return "Pro Tools"
        case (.tools, .persian): return "ابزارهای پیشرفته"
        case (.logs, .english): return "Security Logs"
        case (.logs, .persian): return "گزارش‌های امنیتی"
        }
    }

    static func countryName(_ country: WeatherCountry, _ lang: AppLanguage) -> String {
        switch (country, lang) {
        case (.iran, .english): return "Iran"
        case (.iran, .persian): return "ایران"
        case (.canada, .english): return "Canada"
        case (.canada, .persian): return "کانادا"
        }
    }

    static func weatherCondition(code: Int, isDay: Bool, lang: AppLanguage) -> String {
        if lang == .english {
            switch code {
            case 0: return isDay ? "Clear Sky" : "Clear Night"
            case 1: return "Mainly Clear"
            case 2: return "Partly Cloudy"
            case 3: return "Overcast"
            case 45, 48: return "Foggy"
            case 51, 53, 55: return "Drizzle"
            case 56, 57: return "Freezing Drizzle"
            case 61: return "Light Rain"
            case 63: return "Moderate Rain"
            case 65: return "Heavy Rain"
            case 66, 67: return "Freezing Rain"
            case 71: return "Light Snow"
            case 73: return "Moderate Snow"
            case 75: return "Heavy Snow"
            case 77: return "Snow Grains"
            case 80, 81, 82: return "Rain Showers"
            case 85, 86: return "Snow Showers"
            case 95: return "Thunderstorm"
            case 96, 99: return "Thunderstorm & Hail"
            default: return "Unknown"
            }
        } else {
            switch code {
            case 0: return isDay ? "آسمان صاف" : "شب صاف"
            case 1: return "عمدتاً صاف"
            case 2: return "نیمه‌ابری"
            case 3: return "ابری"
            case 45, 48: return "مه‌آلود"
            case 51, 53, 55: return "نم‌نم باران"
            case 56, 57: return "باران یخ‌زده"
            case 61: return "باران سبک"
            case 63: return "باران متوسط"
            case 65: return "باران شدید"
            case 66, 67: return "باران منجمد"
            case 71: return "برف سبک"
            case 73: return "برف متوسط"
            case 75: return "برف سنگین"
            case 77: return "دانه‌های برف"
            case 80, 81, 82: return "رگبار باران"
            case 85, 86: return "رگبار برف"
            case 95: return "رعد و برق"
            case 96, 99: return "طوفان و تگرگ"
            default: return "نامشخص"
            }
        }
    }
}
