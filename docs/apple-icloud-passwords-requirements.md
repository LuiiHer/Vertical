# Estado de Apple Passwords en Vertical

La integración directa con Apple Passwords y el llavero de iCloud sigue sin verificarse. La extensión de Apple depende de un componente nativo de macOS. Una prueba anterior cargó el manifiesto de la extensión en WebKit. Esa prueba no verificó la comunicación con el componente nativo ni el acceso a credenciales. Apple publica [información de distribución para extensiones de navegador](https://github.com/apple/password-manager-resources/blob/main/quirks/web-browser-extension-distribution-information.json). La firma y la notarización no confirman que ese componente admita Vertical.

B45, la versión pública, usa firma ad hoc. El candidato local B46 tiene firma Developer ID y notarización. Esto permite probar la distribución con esa identidad. La compatibilidad con Apple Passwords y la continuidad de Touch ID requieren pruebas propias en un perfil aislado antes de anunciar soporte.

Consulta [Gestión de contraseñas en Vertical](password-management.md) para las opciones documentadas de instalación y autocompletado.
