import SwiftUI

struct ShieldView: View {
    @Bindable public var state: BrowserState
    let onSetProtection: (Bool) -> Void
    let onManagePermissions: () -> Void
    let onClose: () -> Void

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(state.accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text(state.shieldSiteHost.isEmpty ? tr("Este sitio web") : state.shieldSiteHost)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(tr("Protección de privacidad y permisos"))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary)
                        .padding(5)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())
            }

            Divider().opacity(0.2)

            // Protection Cards
            VStack(spacing: 8) {
                // Ad & Tracker Blocking
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Bloqueo de rastreadores y anuncios"))
                            .font(.system(size: 12, weight: .medium))
                        Text(shieldSubtitle)
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle(tr("Bloqueo de rastreadores y anuncios"), isOn: Binding(
                        get: { state.shieldAdBlockEnabled }, set: onSetProtection
                    ))
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle())
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))

                // Force HTTPS
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Forzar HTTPS seguro"))
                            .font(.system(size: 12, weight: .medium))
                        Text(tr("Actualiza automáticamente conexiones HTTP inseguras"))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle(tr("Forzar HTTPS"), isOn: $state.shieldHttpsOnly)
                        .disabled(true)
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle())
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
            }

            Divider().opacity(0.2)

            // Permissions Section
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("PERMISOS DEL SITIO"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)

                permissionRow(title: tr("Cámara"), icon: "camera", key: "camera")
                permissionRow(title: tr("Micrófono"), icon: "mic", key: "microphone")
                permissionRow(title: tr("Ubicación"), icon: "location", key: "location")
                if !state.shieldSiteHost.isEmpty { Button(tr("Gestionar permisos"), action: onManagePermissions) }
            }
        }
        .padding(14)
        .frame(width: 320)
        .background {
            if state.usesPureSurface {
                state.surfaceVariant == .softWhite ? Color.white : Color.black
            } else {
                VisualEffectBlur(material: .popover, blendingMode: .withinWindow)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(state.usesPureSurface
                        ? (state.surfaceVariant == .softWhite ? Color.black.opacity(0.10) : Color.white.opacity(0.12))
                        : Color.primary.opacity(0.1), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.2), radius: 16, x: 0, y: 8)
    }

    private var shieldSubtitle: String {
        guard state.shieldAdBlockEnabled else {
            return tr("Protección desactivada")
        }
        if state.shieldEngineMode == "ubol" || (state.shieldEngineMode == "auto" && state.shieldUbolActive) {
            return tr("Protección activa · uBlock Origin Lite")
        }
        if state.shieldRustReady {
            return tr("Protección activa · Vertical Shield (adblock-rust)")
        }
        return tr("Protección activa")
    }

    private func permissionRow(title: String, icon: String, key: String) -> some View {
        let mode = state.shieldPermissionStates[key]
            ?? ((state.shieldPermissions[key] ?? false) ? "allow" : "deny")
        let labelText: String
        let tintColor: Color
        switch mode {
        case "allow":
            labelText = tr("Permitido")
            tintColor = state.accentColor
        case "prompt":
            labelText = tr("Preguntar")
            tintColor = state.accentColor
        default:
            labelText = tr("Bloqueado")
            tintColor = .secondary
        }
        return HStack {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundColor(tintColor)
                .frame(width: 18)

            Text(title)
                .font(.system(size: 12))

            Spacer()

            Text(labelText)
                .font(.system(size: 11))
                .foregroundColor(tintColor)
        }
        .padding(.vertical, 2)
    }
}
