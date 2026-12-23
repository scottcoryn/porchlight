import Foundation

enum AppConfig {
    static var supabaseURL: URL {
        URL(string: string("SUPABASE_URL")) ?? URL(string: "https://YOUR_PROJECT.supabase.co")!
    }

    static var supabaseAnonKey: String { string("SUPABASE_ANON_KEY") }

    static var twilioAlertNumber: String { string("TWILIO_ALERT_NUMBER") }

    static var isConfigured: Bool {
        let url = string("SUPABASE_URL")
        let key = string("SUPABASE_ANON_KEY")
        return !url.contains("YOUR_PROJECT") && !key.contains("YOUR_SUPABASE")
    }

    private static func string(_ key: String) -> String {
        guard
            let url = Bundle.main.url(forResource: "Config", withExtension: "plist"),
            let data = try? Data(contentsOf: url),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let value = plist[key] as? String
        else {
            return ""
        }
        return value
    }
}
