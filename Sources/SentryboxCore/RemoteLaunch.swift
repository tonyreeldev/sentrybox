import Foundation

public enum VNCViewer: String, CaseIterable, Codable, Sendable {
    case sentrybox, screenSharing, realVNC, tigerVNC, screens

    /// Identificadores posibles de la app (el primero es el actual).
    public var bundleIDs: [String] {
        switch self {
        case .sentrybox: []
        case .screenSharing: ["com.apple.ScreenSharing"]
        case .realVNC: ["com.realvnc.rvncconnect", "com.realvnc.vncviewer"]
        case .tigerVNC: ["com.tigervnc.tigervnc"]
        case .screens: ["com.edovia.screens.5"]
        }
    }

    public var displayName: String {
        switch self {
        case .sentrybox: "SentryBox (integrado)"
        case .screenSharing: "Compartir pantalla"
        case .realVNC: "RealVNC Viewer"
        case .tigerVNC: "TigerVNC"
        case .screens: "Screens 5"
        }
    }

    public var brewCask: String? {
        switch self {
        case .sentrybox, .screenSharing: nil
        case .realVNC: "realvnc-connect-viewer"
        case .tigerVNC: "tigervnc"
        case .screens: nil
        }
    }

    public var downloadURL: URL? {
        switch self {
        case .sentrybox, .screenSharing: nil
        case .realVNC: URL(string: "https://www.realvnc.com/es/connect/download/viewer/")
        case .tigerVNC: URL(string: "https://tigervnc.org")
        case .screens: URL(string: "https://edovia.com/screens/")
        }
    }

    /// true: se abre con una URL vnc://; false: recibe "host::puerto" como argumento.
    public var opensURL: Bool { self == .screenSharing || self == .screens }
}

public enum RemoteLaunch {
    public static let windowsAppBundleID = "com.microsoft.rdc.macos"
    public static let windowsAppCask = "windows-app"
    public static let windowsAppStoreURL = URL(string: "macappstore://apps.apple.com/app/id1295203466")!

    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// vnc://[:contraseña@]host:puerto (IPv6 entre corchetes, contraseña codificada).
    public static func vncURL(host: String, port: Int, password: String?) -> URL? {
        let bare = Server.normalizeHost(host)
        let hostPart = bare.contains(":") ? "[\(bare)]" : bare
        var text = "vnc://"
        if let password, !password.isEmpty {
            text += ":" + (password.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "") + "@"
        }
        text += "\(hostPart):\(port)"
        return URL(string: text)
    }

    public static func rdpFileContents(host: String, rdp: RDPAccess) -> String {
        var lines = ["full address:s:\(host):\(rdp.port)"]
        if let user = rdp.user, !user.isEmpty { lines.append("username:s:\(user)") }
        if let width = rdp.width, let height = rdp.height {
            lines += ["screen mode id:i:1", "desktopwidth:i:\(width)", "desktopheight:i:\(height)"]
        } else {
            lines.append("screen mode id:i:2")
        }
        if rdp.shareDrives { lines.append("drivestoredirect:s:*") }
        return lines.map { $0 + "\r\n" }.joined()
    }

    public static func rdpFileName(serverName: String) -> String {
        let cleaned = String(serverName.unicodeScalars.map { scalar -> Character in
            if "/:\\".unicodeScalars.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) { return "-" }
            return Character(scalar)
        }).trimmingCharacters(in: .whitespaces)
        return (cleaned.isEmpty ? "servidor" : cleaned) + ".rdp"
    }

    /// Argumento de conexión para RealVNC y TigerVNC ("::" indica puerto, no número de pantalla).
    public static func viewerArgument(host: String, port: Int) -> String {
        (host.contains(":") ? "[\(host)]" : host) + "::\(port)"
    }

    /// Argumentos para los visores que no abren URL. TigerVNC muestra la flecha del sistema
    /// cuando el servidor (p. ej. RealVNC) envía un cursor invisible.
    public static func viewerArguments(_ viewer: VNCViewer, host: String, port: Int) -> [String] {
        let address = viewerArgument(host: host, port: port)
        switch viewer {
        case .tigerVNC: return ["-AlwaysCursor=1", "-CursorType=System", address]
        default: return [address]
        }
    }

    public static func viewer(for access: VNCAccess, default defaultViewer: VNCViewer) -> VNCViewer {
        access.viewer ?? defaultViewer
    }

    /// Orden de terminal para instalar un cask. Sin Homebrew, lo instala antes con el instalador oficial:
    /// `sudo -v` pide la contraseña de administrador una vez (en la terminal, a la vista) y el instalador
    /// corre sin preguntas; después se usa el brew recién instalado (Apple Silicon o Intel).
    public static func installCommand(cask: String, brewPath: String?) -> String {
        if let brewPath { return "\(brewPath) install --cask \(cask)" }
        return "echo 'SentryBox: falta Homebrew; se instala primero. Escribe la contraseña de administrador de esta Mac.' && "
            + "sudo -v && NONINTERACTIVE=1 /bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\" && "
            + "B=$([ -x /opt/homebrew/bin/brew ] && echo /opt/homebrew/bin/brew || echo /usr/local/bin/brew) && "
            + "\"$B\" install --cask \(cask)"
    }

    public static func brewPath() -> String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
