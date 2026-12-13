# SlowDNS HC (solo HTTP Custom)

Instalador de un solo comando para el servidor SlowDNS "HC-only".
Funciona **solo con HTTP Custom** (versión nueva de la app).

## Instalar

En el VPS (Ubuntu/Debian x86_64 con systemd), como root:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/bboyapi/SlowDNS/main/slowdns-hc.sh)
```

Antes creá en tu DNS (Cloudflare, nube gris / solo DNS):
- un registro **A** que apunte a la IP del VPS (ej: `slow.tudominio.com`)
- un registro **NS** que apunte a ese registro A (ej: `ns.tudominio.com`)

El instalador pide el dominio A, el dominio NS y el puerto SSH, y al final
muestra la IP, el NS y la Pubkey para cargar en HTTP Custom (Tipo: Automático).

Abrí también el puerto **53 UDP** en el firewall del panel de tu proveedor.

## Después de instalar

```bash
slowdns-hc              # menú: ver datos, reiniciar, log, desinstalar
slowdns-hc datos        # ver IP, NS y Pubkey
slowdns-hc desinstalar
```

## Archivos

- `slowdns-hc.sh`: el instalador.
- `slowdns`: servidor (x86_64).
- `install.sh`: crea el servicio systemd.

El instalador comprueba el sha256 de `slowdns` e `install.sh` antes de usarlos.
Si cambiás alguno, actualizá `SHA_BIN` / `SHA_INST` al principio de `slowdns-hc.sh`.
