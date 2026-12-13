#!/bin/bash
# =============================================================================
#  Mini instalador SlowDNS HC desde GitHub (solo HTTP Custom, version nueva)
#
#  Instalar (como root, en el VPS):
#    bash <(curl -fsSL https://raw.githubusercontent.com/bboyapi/SlowDNS/main/slowdns-hc.sh)
#
#  Despues de instalar queda el comando:
#    slowdns-hc            menu (ver datos / reiniciar / desinstalar)
#    slowdns-hc datos      ver IP, NS y Pubkey
#    slowdns-hc desinstalar
# =============================================================================
set -u

# ---- Tu repositorio (cambialo si lo subis con otro nombre) ----
REPO="bboyapi/SlowDNS"
RAMA="main"
RAW="https://raw.githubusercontent.com/$REPO/$RAMA"

# sha256 de los archivos del repo (si los cambias, actualiza esto)
SHA_BIN="4b4456d6f8852ddd295c94b1515b3c09e6ba7a1fe29293d496bf3a763b0a71f2"
SHA_INST="544056744ece33877b64405ca1ab149b5e5435ed306add5786ba02176907d14b"

DIR=/root/slowdns
ENV_FILE="$DIR/slowdns.env"
UNIT=/etc/systemd/system/slowdns.service
SVC=slowdns
CMD=/usr/local/bin/slowdns-hc

V='\033[1;32m'; A='\033[1;33m'; R='\033[1;31m'; C='\033[1;36m'; F='\033[0m'
DOM_RE='^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?\.[A-Za-z]{2,}$'

msg()  { echo -e "$*"; }
fallo(){ echo -e "\n${R}❌ $*${F}"; exit 1; }
sha_de(){ sha256sum "$1" 2>/dev/null | awk '{print $1}'; }
env_get(){ grep -E "^$1=" "$ENV_FILE" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'; }
instalado(){ [ -f "$UNIT" ] && [ -f "$ENV_FILE" ]; }

ip_publica() {
    local ip
    ip=$(curl -4 -s --max-time 6 https://ifconfig.me 2>/dev/null)
    [[ "$ip" =~ ^[0-9.]+$ ]] || ip=$(curl -4 -s --max-time 6 https://api.ipify.org 2>/dev/null)
    [[ "$ip" =~ ^[0-9.]+$ ]] || ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    echo "$ip"
}

# Baja un archivo del repo y comprueba su sha256 (si se pasa)
bajar() {
    local nombre="$1" destino="$2" sha="${3:-}" tmp
    tmp=$(mktemp) || fallo "No pude crear un archivo temporal."
    if ! curl -fsSL --max-time 120 "$RAW/$nombre" -o "$tmp" 2>/dev/null && ! wget -qO "$tmp" "$RAW/$nombre" 2>/dev/null; then
        rm -f "$tmp"; fallo "No pude descargar $nombre de github.com/$REPO"
    fi
    if [ -n "$sha" ] && [ "$(sha_de "$tmp")" != "$sha" ]; then
        rm -f "$tmp"; fallo "$nombre descargado no coincide con el sha256 esperado."
    fi
    install -m 0755 "$tmp" "$destino"; rm -f "$tmp"
}

datos() {
    instalado || fallo "SlowDNS HC no está instalado."
    local ip a; ip=$(ip_publica); a=$(cat "$DIR/host_domain" 2>/dev/null)
    msg ""
    msg "${V}✅ SLOWDNS HC${F}"
    msg "──────────────────────────────"
    systemctl is-active --quiet "$SVC" && msg "Estado:  ${V}ACTIVO${F}" || msg "Estado:  ${R}DETENIDO${F}"
    msg "IP:      ${V}$ip${F}"
    msg "NS:      ${V}$(env_get SLOWDNS_DOMAIN)${F}"
    msg "Pubkey:  ${V}$(cat "$DIR/server.pub" 2>/dev/null)${F}"
    msg "Puerto:  53 UDP   ·   SSH: $(env_get SLOWDNS_UPSTREAM_ADDR)"
    msg ""
    msg "${A}HTTP Custom → SlowDNS: Tipo Automático, la IP, el NS y la Pubkey.${F}"
    msg "DNS (nube GRIS):  A ${a:-tu-dominio-A} → $ip   ·   NS $(env_get SLOWDNS_DOMAIN) → ${a:-tu-dominio-A}"
}

desinstalar() {
    [ -f "$DIR/install.sh" ] || fallo "SlowDNS HC no está instalado."
    read -r -p "¿Desinstalar SlowDNS HC? [s/n]: " r
    [[ "${r:-n}" =~ ^[sS] ]] || return 0
    bash "$DIR/install.sh" uninstall
    [ -f "$DIR/ufw_added" ] && ufw delete allow 53/udp >/dev/null 2>&1
    read -r -p "¿Borrar también las claves? (si no, al reinstalar la Pubkey no cambia) [s/n]: " r
    if [[ "${r:-n}" =~ ^[sS] ]]; then rm -rf "$DIR"; rm -f "$CMD"; msg "${V}✅ Desinstalado y borrado.${F}"
    else rm -f "$DIR/ufw_added"; msg "${V}✅ Desinstalado. Claves guardadas en $DIR.${F}"; fi
}

liberar_53() {
    [ -z "$(ss -H -uln 'sport = :53' 2>/dev/null)" ] && return 0
    msg "${A}El puerto 53 UDP está ocupado:${F}"
    ss -ulnp 'sport = :53' 2>/dev/null | sed 's/^/   /'
    read -r -p "¿Apagar el DNS local para liberarlo? (el VPS va a usar 1.1.1.1 y 8.8.8.8) [s/n]: " r
    [[ "${r:-n}" =~ ^[sS] ]] || fallo "Cancelado. No se modificó nada."
    if systemctl list-unit-files 2>/dev/null | grep -q '^systemd-resolved'; then
        systemctl stop systemd-resolved >/dev/null 2>&1
        systemctl disable systemd-resolved >/dev/null 2>&1
        systemctl mask systemd-resolved >/dev/null 2>&1
    fi
    local s p
    for s in dnsmasq named bind9 unbound pdns-recursor coredns; do
        systemctl is-active --quiet "$s" 2>/dev/null && systemctl disable --now "$s" >/dev/null 2>&1
    done
    if [ -L /etc/resolv.conf ] || ! grep -qs '^nameserver' /etc/resolv.conf || grep -qs '^nameserver 127\.0\.0\.5' /etc/resolv.conf; then
        rm -f /etc/resolv.conf; printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf
    fi
    sleep 1
    if [ -n "$(ss -H -uln 'sport = :53' 2>/dev/null)" ]; then
        ss -ulnp 'sport = :53' 2>/dev/null | sed 's/^/   /'
        read -r -p "Sigue ocupado. ¿Cerrar esos procesos a la fuerza? [s/n]: " r
        [[ "${r:-n}" =~ ^[sS] ]] || fallo "Cancelado. El puerto 53 sigue ocupado."
        for p in $(ss -H -ulnp 'sport = :53' 2>/dev/null | grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u); do
            kill "$p" 2>/dev/null; sleep 1; kill -9 "$p" 2>/dev/null
        done
        sleep 1
        [ -z "$(ss -H -uln 'sport = :53' 2>/dev/null)" ] || fallo "No pude liberar el puerto 53."
    fi
    msg "${V}Puerto 53 libre.${F}"
}

instalar() {
    [ "$(id -u)" = 0 ] || fallo "Ejecutalo como root."
    command -v systemctl >/dev/null 2>&1 || fallo "Hace falta systemd."
    [ "$(uname -m)" = x86_64 ] || fallo "Solo para VPS x86_64 (amd64). Este es: $(uname -m)"
    local c
    for c in curl ss sha256sum iptables; do
        command -v "$c" >/dev/null 2>&1 || apt-get install -y curl iproute2 coreutils iptables >/dev/null 2>&1
        command -v "$c" >/dev/null 2>&1 || fallo "Falta el comando $c."
    done
    if instalado; then msg "${A}Ya está instalado.${F}"; datos; exit 0; fi
    if systemctl is-active --quiet slowdns-lcs 2>/dev/null || systemctl is-active --quiet slowdns-epro 2>/dev/null \
       || iptables -t nat -S PREROUTING 2>/dev/null | grep -qE -- "--dport 53 "; then
        fallo "Hay otro SlowDNS funcionando en este VPS. Quitalo primero (comparten el puerto 53)."
    fi

    clear
    msg "${C}──── SLOWDNS HC · instalador ────${F}"
    msg "${A}Funciona solo con HTTP Custom (versión nueva).${F}"
    msg "Antes creá en tu DNS (Cloudflare, nube GRIS): un registro A a la IP de este VPS"
    msg "y un registro NS que apunte a ese registro A."
    msg ""
    local a ns sshp r
    read -r -p "1) Dominio A  (ej: slow.tudominio.com): " a;  a="${a// /}"
    [[ "$a" =~ $DOM_RE ]] || fallo "Dominio inválido: $a"
    read -r -p "2) Dominio NS (ej: ns.tudominio.com):   " ns; ns="${ns// /}"
    [[ "$ns" =~ $DOM_RE ]] || fallo "Dominio inválido: $ns"
    [ "$a" != "$ns" ] || fallo "El dominio A y el NS no pueden ser el mismo."
    sshp=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}'); [ -n "$sshp" ] || sshp=22
    read -r -p "3) Puerto SSH [$sshp]: " r; [ -n "${r:-}" ] && sshp="$r"
    [[ "$sshp" =~ ^[0-9]+$ ]] && [ "$sshp" -ge 1 ] && [ "$sshp" -le 65535 ] || fallo "Puerto inválido."

    liberar_53

    msg "\n${C}Descargando desde github.com/$REPO ...${F}"
    mkdir -p "$DIR" && chown root:root "$DIR" && chmod 755 "$DIR"
    [ "$(sha_de "$DIR/slowdns")" = "$SHA_BIN" ]     || bajar slowdns    "$DIR/slowdns"    "$SHA_BIN"
    [ "$(sha_de "$DIR/install.sh")" = "$SHA_INST" ] || bajar install.sh "$DIR/install.sh" "$SHA_INST"
    msg "   archivos verificados (sha256)"
    echo "$a" > "$DIR/host_domain"

    if [ -f "$ENV_FILE" ]; then
        # Configuracion de una instalacion anterior: se reusan las claves y se actualizan NS y SSH
        sed -i -E "s|^SLOWDNS_DOMAIN=.*|SLOWDNS_DOMAIN=\"$ns\"|" "$ENV_FILE"
        sed -i -E "s|^SLOWDNS_UPSTREAM_ADDR=.*|SLOWDNS_UPSTREAM_ADDR=\"127.0.0.1:$sshp\"|" "$ENV_FILE"
        msg "${A}Reuso las claves anteriores (la Pubkey no cambia).${F}"
    elif [ -f "$UNIT" ]; then
        systemctl disable --now "$SVC" >/dev/null 2>&1; rm -f "$UNIT"; systemctl daemon-reload
    fi

    msg "${C}Instalando el servicio...${F}"
    printf 'auto\n53\n%s\n127.0.0.1:%s\n' "$ns" "$sshp" | bash "$DIR/install.sh" install \
        || fallo "No se pudo instalar (mirá el mensaje de arriba o: journalctl -u $SVC)."
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw allow 53/udp >/dev/null 2>&1 && touch "$DIR/ufw_added"
    fi
    # Deja el comando slowdns-hc para ver datos / desinstalar despues
    ( bajar slowdns-hc.sh "$CMD" "" ) >/dev/null 2>&1 || true
    datos
    msg "\n${A}Abrí también el 53 UDP en el firewall del panel de tu proveedor, si tiene.${F}"
    [ -x "$CMD" ] && msg "Para ver datos o desinstalar después escribí:  ${V}slowdns-hc${F}"
}

menu() {
    while true; do
        clear
        msg "${C}──── SLOWDNS HC ────${F}"
        systemctl is-active --quiet "$SVC" && msg "Estado: ${V}ACTIVO${F}   NS: $(env_get SLOWDNS_DOMAIN)" || msg "Estado: ${R}DETENIDO${F}"
        msg ""
        msg "1) Ver datos de conexión"
        msg "2) Reiniciar servicio"
        msg "3) Ver log en vivo (Ctrl+C para salir)"
        msg "4) Desinstalar"
        msg "0) Salir"
        read -r -p "Opción: " op || exit 0
        case "$op" in
            1) datos ;;
            2) systemctl restart "$SVC"; sleep 2; systemctl is-active --quiet "$SVC" && msg "${V}✅ Reiniciado.${F}" || msg "${R}❌ No arrancó: journalctl -u $SVC${F}" ;;
            3) journalctl -u "$SVC" -n 30 -f ;;
            4) desinstalar; instalado || exit 0 ;;
            0) exit 0 ;;
            *) msg "Opción inválida." ;;
        esac
        echo ""; read -r -p "Enter para continuar..." _ || exit 0
    done
}

case "${1:-}" in
    datos)       datos ;;
    desinstalar) desinstalar ;;
    instalar)    instalar ;;
    *)           if instalado; then menu; else instalar; fi ;;
esac
