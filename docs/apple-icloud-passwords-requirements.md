# Estado de Apple Passwords (iCloud Passwords) en Vertical

La integración directa con Apple Passwords y el llavero de iCloud no está habilitada en macOS para Vertical y mantiene rechazo seguro (`403` local) cuando una extensión intenta conectar con `com.apple.passwordmanager`.

## Hallazgos verificados en B47 / B48

1. **Instalación de la extensión**: En QA sobre B47 se instala iCloud Passwords `3.4.1` (`pejdijmoenmkgeppbflobdenhhabjlaj`) desde Chrome Web Store con el permiso `nativeMessaging` concedido, pero las llamadas `runtime.sendNativeMessage` / `runtime.connectNative` hacia `com.apple.passwordmanager` reciben rechazo local `403` (`host_not_authorized`).
2. **Restricción real de lanzamiento de macOS (`PasswordManagerBrowserExtensionHelper`)**:
   - El manifiesto del sistema (`/System/Cryptexes/App/Library/Google/Chrome/NativeMessagingHosts/com.apple.passwordmanager.json`) apunta a `/System/Cryptexes/App/System/Library/CoreServices/PasswordManagerBrowserExtensionHelper.app/Contents/MacOS/PasswordManagerBrowserExtensionHelper` y permite el origen `chrome-extension://pejdijmoenmkgeppbflobdenhhabjlaj/`.
   - El binario de Apple (`Identifier=com.apple.PasswordManagerBrowserExtensionHelper`) impone **Parent Launch Constraints** firmadas por Apple (`codesign --display --requirements - --entitlements -`): el kernel de macOS solo permite lanzarlo si el proceso padre cumple **al menos una** de estas condiciones:
     - Poseer el entitlement gestionado por Apple `com.apple.developer.web-browser.public-key-credential` (`true`), o
     - Tener un par `(signing-identifier, team-identifier)` compilado directamente por Apple dentro del helper tras integrarse en `apple/password-manager-resources` (`quirks/web-browser-extension-distribution-information.json`) y distribuirse en una actualización de macOS.
3. **Identidad de firma de Vertical y estado del entitlement**:
   - Vertical B47 (`com.vertical.webkit`, Team ID `Z32S5H52U9`, firmado con Developer ID y notarizado) no figura en las Parent Launch Constraints del helper del sistema en macOS ni posee `com.apple.developer.web-browser.public-key-credential` en `Scripts/release/Vertical.entitlements`.
4. **Estado de `apple/password-manager-resources#1978`**:
   - El issue [#1978](https://github.com/apple/password-manager-resources/issues/1978) sigue abierto como issue de seguimiento, no como un PR aceptado en [información de distribución para extensiones de navegador](https://github.com/apple/password-manager-resources/blob/main/quirks/web-browser-extension-distribution-information.json), y la firma Developer ID + notarización por sí solas no conceden la autorización del SO.

## Implementación oficial segura y rechazo fail-closed en Vertical

- `NativeMessagingBridge` y `NativeMessagingHostManifestLocator` mantienen rechazo fail-closed (`hasAuthorizedHost(named: "com.apple.passwordmanager") == false` -> HTTP/estado local `403`) mientras el binario actual no cuente con el entitlement oficial `com.apple.developer.web-browser.public-key-credential`.
- Cuando Apple conceda dicho entitlement en futuras builds firmadas, la ruta oficial en `NativeMessagingBridge.swift` exige simultáneamente:
  1. `com.apple.developer.web-browser.public-key-credential == true` verificado sobre el propio binario vía `SecCodeCopySelf` / `SecCodeCopySigningInformation`.
  2. Paquete CRX3 de editor verificado (`isPublisherCRX3` + `sourceSHA256` + coincidencia estricta de `manifest.key` si existe) con ID exacto `pejdijmoenmkgeppbflobdenhhabjlaj`.
  3. Manifiesto `com.apple.passwordmanager.json` propiedad de `root` (`st_uid == 0`, sin escritura grupal ni pública) únicamente en `/Library/Google/Chrome/NativeMessagingHosts` o `/System/Cryptexes/App/Library/Google/Chrome/NativeMessagingHosts`.
  4. Validación criptográfica del binario del helper mediante `anchor apple and identifier "com.apple.PasswordManagerBrowserExtensionHelper"` en todas las arquitecturas.
- Vertical nunca relaja restricciones de macOS, nunca añade rutas de Chrome de usuario ni omite validación de firma o identidad.

Consulta [Gestión de contraseñas en Vertical](password-management.md) para las opciones documentadas de instalación y autocompletado.
