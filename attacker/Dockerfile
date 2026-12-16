# kalilinux/kali-rolling del 10/12/2026. Los paquetes de apt siguen siendo los del
# momento de construir (Kali es rolling): nmap y el resto pueden cambiar de versión.
FROM kalilinux/kali-rolling@sha256:007d88a0c53beea522372fcb259cf07e2134e1fbeb10ac5dcfdaf2b56a3ee8cd

# http.kali.org redirige a un espejo al azar, y algunos responden 403. Se usa
# kali.download, el CDN oficial de Kali, y se reintenta cada descarga.
RUN grep -rl 'http.kali.org' /etc/apt/ 2>/dev/null | xargs -r sed -i 's#http.kali.org#kali.download#g' \
    && echo 'Acquire::Retries "5";' > /etc/apt/apt.conf.d/80-retries

# El paquete nmap de Kali instala el binario con capabilities de fichero
# (cap_net_raw, cap_net_admin...). Docker no concede NET_ADMIN al contenedor, así
# que el kernel bloquea su ejecución ("Operation not permitted"). Se quitan esas
# capabilities: el contenedor corre como root y ya tiene NET_RAW para -sS.
# "nmap --version" al final hace fallar el build si nmap no se puede ejecutar.
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        nmap ncat curl openssh-client sshpass ftp telnet hydra whatweb jq iproute2 python3 libcap2-bin \
    && rm -rf /var/lib/apt/lists/* \
    && (setcap -r /usr/lib/nmap/nmap 2>/dev/null || true) \
    && nmap --version

COPY scripts/ /opt/ibertex/
RUN chmod +x /opt/ibertex/*.sh

WORKDIR /results
