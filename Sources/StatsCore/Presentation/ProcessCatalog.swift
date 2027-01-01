import Foundation

// Model layer: short "what is this?" texts for common macOS processes (docs/kb/product-spec.md section 2.4).
// Names not in the list get a "Search the web" button that opens the browser. Mac Stats itself sends nothing.

public enum ProcessCatalog {
    /// Exact process names (as macOS reports them) and what they do, in plain words.
    static let known: [String: String] = [
        "MacStats": "Mac Stats itself (this app).",
        // Mac Stats' own line for what it cannot measure one by one
        "System and other users": "Processes of macOS (root) and other users. They cannot be measured one by one.",
        // System core
        "kernel_task": "The macOS kernel. High CPU often means it is slowing the Mac down to keep it cool.",
        "launchd": "Starts and stops every other process on the Mac.",
        "WindowServer": "Draws everything on the screen. Busy with many windows, displays or animations.",
        "loginwindow": "Runs your login session and the lock screen.",
        "logd": "Collects the system log.",
        "syslogd": "Collects older-style system log messages.",
        "configd": "Keeps network and system settings up to date.",
        "powerd": "Manages power, sleep and battery.",
        "thermalmonitord": "Watches the Mac's temperature.",
        "hidd": "Handles the keyboard, mouse and trackpad.",
        "coreaudiod": "Plays and records all sound.",
        "bluetoothd": "Runs Bluetooth.",
        "airportd": "Runs Wi-Fi.",
        "locationd": "Finds the Mac's location for apps that ask.",
        "runningboardd": "Decides which apps may run in the background.",
        "distnoted": "Passes notifications between processes.",
        "cfprefsd": "Reads and writes app settings.",
        "UserEventAgent": "Runs small system helpers when events happen.",
        "kernelmanagerd": "Loads kernel and system extensions.",
        "fseventsd": "Tells apps when files change.",
        "diskarbitrationd": "Mounts and unmounts disks.",
        "apfsd": "Maintains APFS disks.",
        "usbd": "Handles USB devices.",
        "opendirectoryd": "Looks up users, groups and passwords.",
        "ReportCrash": "Writes a report when an app crashes.",
        "spindump": "Records what a hanging app is doing.",
        "sysdiagnose": "Collects system information for a bug report.",
        "coresymbolicationd": "Turns crash data into readable reports.",
        "dasd": "Schedules background tasks for a good time.",
        "coreduetd": "Learns usage patterns to schedule background work.",
        "symptomsd": "Watches network problems and data use.",
        "trustd": "Checks certificates for secure connections.",
        "secd": "Syncs passwords and keys (iCloud Keychain).",
        "securityd": "Handles the keychain and security checks.",
        "tccd": "Checks app permissions (camera, files, screen).",
        "syspolicyd": "Checks apps before they open (Gatekeeper).",
        "XprotectService": "Apple's built-in malware scan.",
        "XProtect": "Apple's built-in malware scan.",
        "sandboxd": "Enforces app sandbox rules.",
        // Spotlight and indexing
        "mds": "Spotlight: keeps the search index up to date.",
        "mds_stores": "Spotlight: writes the search index. Busy after large file changes.",
        "mdworker": "Spotlight: reads files to index them.",
        "mdworker_shared": "Spotlight: reads files to index them.",
        "corespotlightd": "Indexes app content for Spotlight.",
        "Spotlight": "The Spotlight search window.",
        // Photos, media and machine learning
        "photoanalysisd": "Photos: finds faces and scenes in your library.",
        "photolibraryd": "Photos: manages the photo library.",
        "mediaanalysisd": "Analyzes photos and videos (text, objects, faces).",
        "VTDecoderXPCService": "Decodes video for apps.",
        "VTEncoderXPCService": "Encodes video for apps.",
        "QuickLookUIService": "Shows Quick Look previews.",
        "suggestd": "Finds suggestions from your mail and messages.",
        "knowledge-agent": "Learns usage patterns for Siri suggestions.",
        "siriknowledged": "Prepares Siri knowledge.",
        "assistantd": "Siri.",
        // iCloud, sync and networking
        "cloudd": "iCloud: syncs data with Apple servers.",
        "bird": "iCloud Drive: syncs files. Busy during uploads and downloads.",
        "fileproviderd": "Syncs cloud files (iCloud Drive, Dropbox, OneDrive).",
        "nsurlsessiond": "Downloads and uploads in the background for apps.",
        "apsd": "Receives push notifications from Apple.",
        "akd": "Handles Apple Account sign-in.",
        "rapportd": "Connects nearby Apple devices (Handoff, AirDrop).",
        "sharingd": "AirDrop and Handoff.",
        "mDNSResponder": "Finds names on the network (DNS and Bonjour).",
        "networkserviceproxy": "iCloud Private Relay and network proxies.",
        "nehelper": "Helps VPN and network extensions.",
        "neagent": "Runs VPN connections.",
        "netbiosd": "Finds Windows computers on the network.",
        "parsecd": "Spotlight and Safari suggestions from the web.",
        "CloudTelemetryService": "Sends Apple diagnostic data, if you allowed it.",
        // Updates, backup and the App Store
        "softwareupdated": "Checks for and downloads macOS updates.",
        "softwareupdate": "Installs macOS updates.",
        "installd": "Installs apps and updates.",
        "appstoreagent": "App Store downloads and updates.",
        "storedownloadd": "App Store downloads.",
        "commerce": "App Store purchases.",
        "backupd": "Time Machine: backs up your files.",
        "backupd-helper": "Time Machine helper.",
        "diskimagesiod": "Reads disk images (.dmg).",
        // Apple apps and UI
        "Finder": "The Finder.",
        "Dock": "The Dock, Launchpad and Mission Control.",
        "SystemUIServer": "Menu bar items from macOS.",
        "ControlCenter": "Control Center and its menu bar items.",
        "NotificationCenter": "Notifications and widgets.",
        "Safari": "The Safari browser.",
        "com.apple.WebKit.WebContent": "Safari or another app showing a web page. One per tab.",
        "com.apple.WebKit.Networking": "Loads web pages for Safari and other apps.",
        "com.apple.WebKit.GPU": "Draws web pages for Safari and other apps.",
        "Mail": "Apple Mail.",
        "Messages": "Apple Messages.",
        "Music": "Apple Music.",
        "Photos": "Apple Photos.",
        "Xcode": "Apple's developer tool.",
        // Common third-party apps
        "Google Chrome": "The Chrome browser.",
        "Google Chrome Helper": "Chrome: one helper per tab or extension.",
        "Google Chrome Helper (Renderer)": "Chrome: draws one tab or extension.",
        "Google Chrome Helper (GPU)": "Chrome: uses the graphics chip for all tabs.",
        "firefox": "The Firefox browser.",
        "Slack": "The Slack app.",
        "Slack Helper": "Slack: a helper process.",
        "Code Helper": "Visual Studio Code: a helper (extensions, language tools).",
        "Electron": "An app built with Electron (web-based desktop app).",
        "Dropbox": "Dropbox: syncs files.",
        "OneDrive": "Microsoft OneDrive: syncs files.",
        "zoom.us": "Zoom meetings.",
        "Microsoft Teams": "Microsoft Teams.",
        "Spotify": "Spotify music.",
        "Docker": "Docker: runs containers.",
        "com.docker.backend": "Docker: runs containers.",
    ]

    /// What a process is, or nil when it is not in the list. Also matches names macOS cut short
    /// ("com.apple.WebKi") and helpers with a suffix ("Google Chrome Helper (Plugin)").
    public static func describe(_ name: String) -> String? {
        if let d = known[name] { return d }
        if name.count >= 12, let hit = known.keys.filter({ $0.hasPrefix(name) }).min(by: { $0.count < $1.count }) {
            return known[hit]
        }
        if let base = known.keys.filter({ name.hasPrefix($0 + " ") }).max(by: { $0.count < $1.count }) {
            return known[base]
        }
        return nil
    }

    /// A web search for a process name, opened in the browser (DuckDuckGo, no account needed).
    public static func searchURL(for name: String) -> URL {
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: "macOS process \"\(name)\"")]
        return c.url!
    }
}
