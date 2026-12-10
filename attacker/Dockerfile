FROM kalilinux/kali-rolling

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
