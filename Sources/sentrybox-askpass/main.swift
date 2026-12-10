import Foundation
import SentryboxCore

// Ayudante SSH_ASKPASS: ssh lo ejecuta con la pregunta como argumento.
// Solo responde la contraseña de login, leída del Llavero; nunca la escribe en stderr.
let prompt = CommandLine.arguments.dropFirst().first ?? ""
guard AskpassPolicy.shouldAnswer(prompt: prompt, expect: ProcessInfo.processInfo.environment["SENTRYBOX_EXPECT"]),
      let account = ProcessInfo.processInfo.environment["SENTRYBOX_SECRET"],
      let secret = try? SecretVault(store: Keychain()).get(account) else {
    exit(1)
}
FileHandle.standardOutput.write(Data((secret + "\n").utf8))
exit(0)
