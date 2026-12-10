FROM kalilinux/kali-rolling

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        nmap ncat curl openssh-client sshpass ftp telnet hydra whatweb jq iproute2 python3 \
    && rm -rf /var/lib/apt/lists/*

COPY scripts/ /opt/ibertex/
RUN chmod +x /opt/ibertex/*.sh

WORKDIR /results
