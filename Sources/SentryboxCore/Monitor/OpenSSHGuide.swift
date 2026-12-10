import Foundation

/// Órdenes para activar OpenSSH en un Windows sin SSH (se copian y se pegan en PowerShell como administrador).
public enum OpenSSHGuide {
    static let firewall = "if (-not (Get-NetFirewallRule -Name sshd -ErrorAction SilentlyContinue)) { New-NetFirewallRule -Name sshd -DisplayName 'OpenSSH Server (sshd)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 }"

    /// Windows Server 2019 o posterior, Windows 10 y 11.
    public static let modernScript = """
    Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
    Start-Service sshd
    Set-Service -Name sshd -StartupType Automatic
    \(firewall)
    """

    /// Windows Server 2016 y anteriores: primero el instalador MSI oficial.
    public static let legacyURL = URL(string: "https://github.com/PowerShell/Win32-OpenSSH/releases/latest")!

    public static let legacyScript = """
    Start-Service sshd
    Set-Service -Name sshd -StartupType Automatic
    \(firewall)
    """
}
