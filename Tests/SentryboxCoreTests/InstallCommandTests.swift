import Testing
@testable import SentryboxCore

@Suite struct InstallCommandTests {
    @Test func withHomebrewInstallsCaskOnly() {
        let c = RemoteLaunch.installCommand(cask: "windows-app", brewPath: "/usr/local/bin/brew")
        #expect(c == "/usr/local/bin/brew install --cask windows-app")
    }

    @Test func withoutHomebrewInstallsItFirst() {
        let c = RemoteLaunch.installCommand(cask: "windows-app", brewPath: nil)
        // Pide la contraseña de administrador una vez, en la terminal, antes del instalador oficial no interactivo.
        #expect(c.hasPrefix("echo "))
        #expect(c.contains("sudo -v && NONINTERACTIVE=1 /bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""))
        // Luego usa el brew recién instalado (Apple Silicon o Intel) para el cask.
        #expect(c.hasSuffix("&& \"$B\" install --cask windows-app"))
        #expect(c.contains("/opt/homebrew/bin/brew") && c.contains("/usr/local/bin/brew"))
    }
}
