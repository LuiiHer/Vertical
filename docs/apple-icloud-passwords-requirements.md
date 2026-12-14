# Requisitos y Evaluación Técnica: Integración de Apple iCloud Passwords en Vertical Alpha

Este documento detalla la investigación técnica, el análisis de seguridad y compatibilidad de la extensión oficial **Apple iCloud Passwords** (`pejdijmoenmkgeppbflobdenhhabjlaj`) sobre la arquitectura de **Vertical Alpha** (`com.vertical.webkit`), así como los pasos para el registro oficial ante Apple cuando se adquiera una membresía del Apple Developer Program.

---

## 1. Estado Actual de la Extensión Oficial en macOS

* **Identificador de Extensión**: `pejdijmoenmkgeppbflobdenhhabjlaj`
* **Versión Evaluada**: `3.4.0_0` (Manifest V3)
* **Ubicación en el Sistema**: En instalaciones de navegadores basados en Chromium / WebKit con la extensión instalada desde Chrome Web Store o Edge Addons.
* **Compatibilidad de Manifiesto con WebKit**:
  - Validado empíricamente con `WKWebExtension(resourceBaseURL:)` en macOS Sequoia 15.4+ / SDK 15.4+.
  - Resultado: **0 errores de análisis**. Manifiesto y scripts declarativos son 100% compatibles con `WKWebExtensionController`.
  - El contexto `WKWebExtensionContext` se crea y se carga exitosamente (`isLoaded: true`).

---

## 2. Mecanismo de Comunicación: Native Messaging & Helper de Apple

La extensión oficial no almacena credenciales ni interactúa directamente con la base de datos de iCloud; en su lugar, utiliza la API WebExtensions Native Messaging:

```javascript
chrome.runtime.sendNativeMessage("com.apple.passwordmanager", payload, responseCallback);
```

En la arquitectura de WebKit (`WKWebExtensionController`), este mensaje se entrega al delegado nativo:

```swift
func webExtensionController(_ controller: WKWebExtensionController,
                            sendMessage message: Any,
                            toApplicationWithIdentifier applicationIdentifier: String?,
                            for extensionContext: WKWebExtensionContext,
                            replyHandler: @escaping (Any?, Error?) -> Void)
```

El helper binario responsable de procesar estos mensajes en macOS se ubica en:
`/System/Cryptexes/App/System/Library/CoreServices/PasswordManagerBrowserExtensionHelper.app/Contents/MacOS/PasswordManagerBrowserExtensionHelper`

---

## 3. Barrera de Seguridad de Apple: Restricciones de Kernel (Parent Launch Constraints)

Al inspeccionar los metadatos de firma de código del helper de Apple mediante:
```bash
codesign -d -vvvv /System/Cryptexes/App/System/Library/CoreServices/PasswordManagerBrowserExtensionHelper.app
```
Se observa la presencia de:
`Launch Constraints: Has Parent Launch Constraints`

### ¿Qué significa esto?
A partir de macOS Sonoma y reforzado en macOS Sequoia (15.5+), Apple utiliza restricciones de lanzamiento a nivel de kernel (AMFI - Apple Mobile File Integrity). Un binario hijo protegido por `Parent Launch Constraints` solo puede ser ejecutado si el proceso padre (el navegador que lo invoca) cumple con reglas criptográficas estrictas codificadas en el sistema operativo:
1. El binario padre debe estar firmado con un **Apple Developer ID** válido emitido por Apple.
2. El **Team ID** y el **Bundle Identifier** del proceso padre deben coincidir con la lista blanca compilada en las políticas del sistema.
3. Si un proceso con firma ad-hoc (`codesign -s -`) o con un Personal Team gratuito intenta lanzar o comunicarse directamente con el helper, el kernel de macOS bloquea inmediatamente la ejecución con `SIGKILL` / `EPERM`.

---

## 4. Registro Oficial en Apple: `password-manager-resources`

Apple mantiene un repositorio público donde gestiona la distribución y allowlist de extensiones de navegadores para iCloud Passwords:
[https://github.com/apple/password-manager-resources/blob/main/quirks/web-browser-extension-distribution-information.json](https://github.com/apple/password-manager-resources/blob/main/quirks/web-browser-extension-distribution-information.json)

En este registro figuran navegadores como Google Chrome, Microsoft Edge, Brave, Vivaldi, Arc y Helium. Cada entrada requiere la siguiente estructura:

```json
{
  "bundle-identifier": "com.vertical.webkit",
  "team-identifier": "XXXXXXXXXX",
  "cdn-url": "https://vertical-browser.org/downloads/vertical-alpha.dmg"
}
```

### Requisitos obligatorios de Apple para aprobar el PR:
1. **Developer ID de Pago**: Se requiere una cuenta activa en el Apple Developer Program ($99/año) para generar un certificado `Developer ID Application`.
2. **Notarización de Apple**: El binario del navegador debe estar notarizado por el Apple Notary Service (`xcrun notarytool submit`). Apple rechaza inclusiones en la allowlist si el binario distribuido no está notarizado.
3. **Distribución Pública Verificable**: Se debe proporcionar una URL pública directa (`cdn-url`) donde Apple pueda descargar y verificar la firma criptográfica y el Team ID del navegador.

### Estado Actual de las Firmas en este Equipo:
- Firma actual de Vertical Alpha: **Ad-hoc (`codesign -s -`)**, sin Team ID asignado.
- Identidad local disponible en Keychain: `Apple Development: <local-signing-identity>`.
- **Limitación de Personal Team**: El Team ID `<PERSONAL_TEAM_ID>` corresponde a un equipo personal gratuito. Los equipos gratuitos no tienen acceso a certificados `Developer ID Application` ni al servicio de notarización de Apple, por lo que Apple no aceptará una solicitud de allowlist con este Team ID en su repositorio oficial.

---

## 5. Solución Implementada en Vertical Alpha: AutoFill Nativo con Touch ID

Para garantizar que los usuarios de Vertical Alpha disfruten de autocompletado y guardado seguro de contraseñas sin depender del pago de membresías ni de la aprobación de Apple:

1. **Keychain Services Nativo**: Vertical Alpha utiliza la API nativa de macOS `SecItemAdd` / `SecItemCopyMatching` con clase `kSecClassInternetPassword`.
2. **Protección Biométrica Touch ID**: Cada operación de recuperación de contraseñas está vinculada a `SecAccessControl` con flags `.userPresence` / `.biometryCurrentSet`, requiriendo confirmación con la huella dactilar del usuario en el Secure Enclave.
3. **Aislamiento por Origen**: Las credenciales se almacenan estrictamente asociadas al host web (`kSecAttrServer`), evitando filtraciones entre dominios.
4. **Cero Dependencias Externas**: Funciona de forma 100% autónoma en cualquier Mac, con rendimiento instantáneo y máxima privacidad.

---

## 6. Plantilla de Solicitud (Pull Request) para Cuando se Adquiera Apple Developer

Cuando se cuente con la suscripción de Apple Developer Program y el certificado Developer ID, los pasos a seguir serán:

1. Firmar el bundle:
   ```bash
   codesign --force --options runtime --sign "Developer ID Application: Your Name (TEAM_ID)" "build/Vertical Alpha.app"
   ```
2. Crear archivo `.dmg` o `.zip` y notarizar con Apple:
   ```bash
   xcrun notarytool submit "VerticalAlpha.dmg" --keychain-profile "notary-profile" --wait
   xcrun stapler staple "VerticalAlpha.dmg"
   ```
3. Alojar el instalador en un servidor accesible públicamente.
4. Enviar un Pull Request al repositorio `apple/password-manager-resources` modificando `quirks/web-browser-extension-distribution-information.json`:

```json
{
  "bundle-identifier": "com.vertical.webkit",
  "team-identifier": "<TEAM_ID>",
  "cdn-url": "https://<DOMINIO>/VerticalAlpha.dmg"
}
```

Título sugerido del PR:
`Add Vertical WebKit Browser to web-browser-extension-distribution-information.json`
