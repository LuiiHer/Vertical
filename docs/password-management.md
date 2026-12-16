# Password Management in Vertical

We recommend Bitwarden if you want a password manager in Vertical. Its [browser, desktop, and mobile clients are open source](https://github.com/bitwarden/clients), and it keeps your logins in an [end-to-end encrypted vault](https://bitwarden.com/help/what-encryption-is-used/) you can use across devices. Bitwarden is optional and installed separately. Vertical does not require a Vertical account. If you choose Bitwarden, you sign in to a separate Bitwarden account.

## Install the official Bitwarden extension

Vertical extensions require **macOS 15.4 or later**. Extension compatibility varies. See [Known Issues](../KNOWN_ISSUES.md).

1. In a regular Vertical window, open **Settings** with **⌘,**, then select **Passwords and Extensions**.
2. Under **Extensions**, click **Install from Chrome Web Store…**.
3. Paste the URL of the [Bitwarden Password Manager listing by Bitwarden Inc.](https://chromewebstore.google.com/detail/bitwarden-password-manage/nngceckbapebfimnlniiiahkandclblb), or enter its extension ID, `nngceckbapebfimnlniiiahkandclblb`. Click **Download & Verify**.
4. Review the extension name, requested permissions, and site access in Vertical’s confirmation sheet. Click **Add** if you agree.
5. Open **Extensions** in the browser controls, select **Bitwarden**, and sign in. See [Bitwarden’s browser extension guide](https://bitwarden.com/help/getting-started-browserext/) for account setup and vault basics.

## Import existing passwords

Follow [Bitwarden’s import instructions](https://bitwarden.com/help/import-data/) for your current browser or password manager. Use a direct import if Bitwarden supports it for that source. If you must export to CSV, treat the file as plaintext. Save it temporarily in a local folder that does not sync, and keep it out of email, chat, and shared folders. After importing, check that representative logins are present and work before removing anything from your old manager. Then delete the CSV and remove it from the Trash. Avoid importing the same file twice, as this can create duplicates.

## Fill when you choose

We recommend manual autofill. On the sign-in page, check the site’s domain, open Bitwarden, and choose the matching login to fill. Leave autofill on page load disabled. See [Bitwarden’s autofill guide](https://bitwarden.com/help/auto-fill-browser/) for the available controls.

## Touch ID and Apple Passwords

Use your Bitwarden master password as the fallback. Touch ID in the extension depends on working communication with the official Bitwarden desktop app and a compatible Vertical build. If your setup offers biometric or synchronized unlock, follow [Bitwarden’s biometrics guide](https://bitwarden.com/help/biometrics/) for the desktop app and verify that unlock works in your extension. Touch ID continuity after a change in signing identity is unverified. Developer ID signing and notarization do not establish compatibility with Bitwarden unlock or Apple Passwords. See the [Apple Passwords status](apple-icloud-passwords-requirements.md).
