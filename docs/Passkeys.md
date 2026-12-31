# Passkeys in Rise

Rise's pages are Chromium's, and so is their WebAuthn: the engine finds security keys, asks
password manager extensions, makes a phone's QR code and keeps its own Touch ID passkeys. Rise
doesn't touch key material, or `navigator.credentials` except on sites told to use a security key
first (below).

What it asks is on Rise's own card, under the page's bar, rather than in Chrome's dialog. Engine patch
`0067` hands each step to Rise as an `RCPasskeyStep`, which carries its answers back; a step Rise
doesn't draw (Google Password Manager's) still gets Chrome's dialog. `PasskeyCoordinator` keeps one
card for each page's request, `PasskeyStep` has the words, `PasskeyPicture` the drawing and
`PasskeyMotion` how one step gives way to the next. `rise://debug` shows every step without a key or
a phone, and `python3 scripts/test-chromium-live.py securitykeys` runs real requests with a virtual
key whose PIN is 1234. It can't stand in for a real key: try one by hand after changing any of this.

| Where the passkey is | What Rise needs |
|---|---|
| A security key, such as a YubiKey, over USB | Nothing. The engine talks to the key itself (`device/fido/hid`), not through Apple's passkey API. |
| A password manager extension, such as 1Password or Bitwarden | The extension, from the Chrome Web Store. Its desktop app connects as below. |
| A phone, by QR code | Bluetooth, which macOS asks for the first time; the engine handles the rest (`device/fido/cable`). |
| This Mac, with Touch ID | A provisioning profile for Rise, which any developer account makes without review (below). |
| iCloud Keychain / Apple Passwords | Apple's approval of the browser entitlement (below). Without it the engine leaves that option out. |

## Touch ID passkeys

The engine keeps these in the Secure Enclave, in the keychain group `<team>.dev.bartosz.Rise.webauthn`
(patch `0017` makes the group follow the identity Rise is signed with). Claiming a keychain group is a
restricted entitlement on macOS, so it has to come with a provisioning profile, but the profile is
self-serve: no request, no review. Passkeys made this way stay on this Mac. Step by step, for doing it
on another Mac: [TouchIDPasskeyProfile.md](TouchIDPasskeyProfile.md).

1. At [developer.apple.com/account/resources](https://developer.apple.com/account/resources/identifiers/list),
   under **Identifiers**, add an **App ID** for macOS with the explicit bundle ID `dev.bartosz.Rise`
   if there isn't one. It needs no capabilities ticked.
2. Under **Profiles**, add a **Developer ID** profile (in Distribution) for that App ID, with the
   **Developer ID Application** certificate Rise is signed with, and download it.
3. Put it in `~/Library/Application Support/Rise/Signing/`. `./scripts/build.sh` finds it there (or in
   Xcode's profile folders, or at `RISE_PROVISIONING_PROFILE`) and signs Rise with the passkey keychain
   group, under the hardened runtime with Chrome's own device entitlements (camera, microphone,
   location, photos, printing, USB and Bluetooth).

The build says `Touch ID passkeys: True` when signing authorizes the group; verify the authenticator
and a real registration separately. A profile installed in Rise's `Signing` folder selects its matching
certificate automatically, including Developer ID on a Mac that also has development certificates.
The signing script only uses a profile made for
`dev.bartosz.Rise`, with the certificate it's signing with and not yet expired, and claims only what that
profile allows, so a wrong profile is passed over rather than stopping Rise from launching. Keep profiles
out of the repository.

## Password manager extensions

Password managers can offer passkeys through page integration. Rise's native messaging connects the
extension to its desktop app. The 1Password page-integration route was tested end to end below; this
does not establish compatibility with every password manager or with every `webAuthenticationProxy`
integration.

Their desktop apps register *native messaging hosts* with the browsers they know, never Rise. At launch
Rise links the hosts registered for Chrome and Chromium into its own `NativeMessagingHosts` folder
(`NativeMessagingHosts.swift`), so an extension reaches its app as it does in Chrome. 1Password's app
also checks which browser is asking: add Rise in 1Password ▸ Settings ▸ Browser ▸ **Add Browser**. It
only lists code-signed apps in the Applications folder.

Use **Developer ID Application** signing for 1Password's desktop connection. On this Mac, 1Password
8.12.40 rejected the Apple Development signature as `UnknownBrowser` even with Rise in the trusted
list; the Developer ID signature connected successfully, sharing the unlocked account with extension
8.12.42.36. The extension was installed from the Web Store, and a disposable webauthn.io registration
and sign-in succeeded with the site identifying its provider as 1Password. No Apple browser-passkey
entitlement was claimed. This is the extension route, not Apple Passwords AutoFill.

The live transport check exercises a registered native host and its extension allowlist:
`python3 scripts/test-chromium-live.py extensions`. It also checks tab APIs, content scripts,
popups, pinning, shortcuts and extension-initiated `chrome.action.openPopup()`, including rejection
of a duplicate request without replacing the visible popup. Patch `0019` routes that API to Rise;
without it Chromium required Chrome's toolbar and returned `Browser window has no toolbar`.
`python3 scripts/test-chromium-live.py passkeys` uses a genuinely
provisioned app to check platform authenticator availability, relying-party isolation and cancellation.
It intentionally creates no credential and is not an end-to-end Touch ID sign-in test. Both Apple
Development and Developer ID signed runs passed on this Mac on 23 October 2026.

The interactive local test also passed: `rise-touchid-test-20261023` registered using Chromium's
"This passkey will only be saved on this device" dialog and the owner's Touch ID, then signed in.
webauthn.io identified it as a **device-bound passkey**, transport `internal`, provider **Chromium
Browser** (AAGUID `b5397666-4885-aa6b-cebf-e52262a439a2`). The 1Password test was separately identified
as a **synced passkey**, provider **1Password** (AAGUID `bada5566-a7aa-401f-bd96-45619a55120d`). The
owner completed credential creation and physical Touch ID; no virtual authenticator stood in for it.

Developer ID signing uses the profile's **Production** CloudKit database and push environment;
development signing keeps **Development**. The databases are separate and signing does not migrate
their data. See [TouchIDPasskeyProfile.md](TouchIDPasskeyProfile.md).

### A security key before the extension

Such an extension replaces the page's `navigator.credentials.get` and `create`, so it hears of a
request first, and Rise's card opens only once it lets go. 1Password 8.12.51 lets go by itself when
the site hints at security keys alone, when it's unlocked and has no passkey for the site, and when
it's locked and none of the keys the site lists are its own. Locked, with a site that lists none, it
asks to be unlocked first (read in its code, not tried with an account).

**Site Settings ▸ Use Security Key First**, in the site controls, turns that around for one site and
the subdomains under it (`SecurityKeyFirst.swift`), and reloads the page. The engine runs Rise's page
scripts before any extension's, so on those sites one fixes the browser's own two functions in place,
in every frame and in windows the site opens, each adding the hint `security-key`: the card then
starts at the key, with Other Ways for the rest. A passkey the site wants kept on this Mac is asked
for as it was. Frames go by the page they're in. Pages on every other site get no script at all.
A private window's choices go with it.

`securitykeys` checks this with a stand-in for a locked extension. With 1Password's own extension
(no account, its desktop app out of reach) on 31 December 2026, it took a plain request before the
card opened, stepped aside for a hinted one, and heard nothing with the switch on.

## Diagnostics

Rise records local macOS unified logs under subsystem `dev.bartosz.Rise`:

- `AuthenticationSetup`: framework/profile presence, isolated-profile status and engine startup.
- `NativeMessaging`: registration counts and filesystem error domain/code; native-host launch results
  and channel closure. `onePassword=1` identifies the 1Password helper; other host names are omitted.
- `ExtensionPopup`: requests, presentation, refusals and closure before a pending response.
- `Passkeys`: signed keychain-group availability, platform-availability failure reasons, WebAuthn
  request start/end, UI cancellation, failure codes and successful authenticator type.

In Console.app, select this Mac and filter by the subsystem, or use:

```sh
/usr/bin/log show --last 1h --style compact --predicate 'subsystem == "dev.bartosz.Rise"'
/usr/bin/log stream --style compact --predicate 'subsystem == "dev.bartosz.Rise"'
```

These diagnostics deliberately omit URLs/relying-party IDs, usernames, credential IDs, keys,
challenges, native message contents and host paths. They are not uploaded by Rise. macOS manages
their retention; collect them soon after a failure. A request ending is not proof of success:
look for the separate success event. Extension-intercepted passkeys may stay entirely inside
1Password and therefore do not produce Chromium passkey lifecycle events.

Native launch result codes: `0` success, `1` invalid host name, `2` registration not found,
`3` extension not allowed, `4` helper failed to start. Channel-close reason codes: `0` host exited
(normal for one-shot native messages too), `1` invalid name, `2` not found, `3` forbidden,
`4` failed to start, `5` transport/input-output error. Other passkey enum codes follow the pinned
Chromium revision's `InterestingFailureReason`, `FidoRequestType` and `AuthenticatorType` definitions.

Rise can log that the helper connected, but it cannot read 1Password's internal browser-trust
decision. For `UnknownBrowser` or vault-unlock problems, inspect 1Password's own BrowserSupport
logs as well, and confirm the running copy is Developer ID signed in `/Applications`.

## iCloud Keychain passkeys

These go through Apple's `ASAuthorization` browser API, which needs the restricted
`com.apple.developer.web-browser.public-key-credential` entitlement. The Account Holder of an organization
developer account requests it with the
[macOS Browsers Passkeys form](https://developer.apple.com/contact/request/macos-browsers-passkeys/);
once Apple approves, the capability shows on Rise's App ID, and a profile made after that carries it,
which `sign-app.py` then claims too. Until then, the same passkeys work from an iPhone by QR code.

For the form: Rise is a general-purpose macOS 14+ browser (`dev.bartosz.Rise`) on its own Chromium fork,
declaring HTTP and HTTPS, with an address and search field, tabs, history and back and forward, opening
each URL at its own address.

## References

- [Apple: The browser public-key-credential entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential)
- [Apple: TN3125, provisioning profiles and restricted entitlements](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)
- [1Password: Connect additional browsers](https://support.1password.com/additional-browsers/)
