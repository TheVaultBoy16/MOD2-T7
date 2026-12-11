"""Genera el sistema de ficheros falso de Cowrie personalizado para Ibertex.

Parte del fs.pickle que trae Cowrie y lo convierte en el servidor SFTP de la DMZ
de Ibertex con el que intercambian ficheros los transportistas (ibx-dmz-sftp01):

- quita las huellas de fábrica: usuario «phil» («Phil California»), grupo
  vboxsf de VirtualBox, hostname svr04 y /etc/os-release vacío;
- añade el administrador ibxadmin, la cuenta SFTP «transportes» y sus ficheros;
- deja cebos (honeytokens) cuyo acceso queda registrado en el log de Cowrie.

Todos los datos son ficticios. Se ejecuta al construir la imagen:
    python3 customize_fs.py <fs.pickle original> <fs.pickle de salida>
"""
import pickle
import sys
import time

# Índices de cada entrada (cowrie/shell/fs.py)
A_NAME, A_TYPE, A_UID, A_GID, A_SIZE, A_MODE, A_CTIME, A_CONTENTS, A_TARGET, A_REALFILE = range(10)
T_LINK, T_DIR, T_FILE = 0, 1, 2
NOW = int(time.mktime((2026, 11, 20, 9, 30, 0, 0, 0, 0)))

HOSTNAME = "ibx-dmz-sftp01"


def find(tree, path):
    node = tree
    for part in [p for p in path.split("/") if p]:
        node = next((c for c in node[A_CONTENTS] if c[A_NAME] == part), None)
        if node is None:
            return None
    return node


def mkdir(tree, path, uid=0, gid=0, mode=0o755):
    node = tree
    for part in [p for p in path.split("/") if p]:
        child = next((c for c in node[A_CONTENTS] if c[A_NAME] == part), None)
        if child is None:
            child = [part, T_DIR, uid, gid, 4096, 0o40000 | mode, NOW, [], None, None]
            node[A_CONTENTS].append(child)
        node = child
    return node


def write(tree, path, text, uid=0, gid=0, mode=0o644):
    """Crea o sustituye un fichero (también si antes era un enlace)."""
    parent_path, name = path.rsplit("/", 1)
    parent = mkdir(tree, parent_path or "/")
    data = text.encode()
    parent[A_CONTENTS] = [c for c in parent[A_CONTENTS] if c[A_NAME] != name]
    parent[A_CONTENTS].append([name, T_FILE, uid, gid, len(data), 0o100000 | mode, NOW, data, None, None])


def edit(tree, path, fn):
    node = find(tree, path)
    text = fn(node[A_CONTENTS].decode())
    node[A_CONTENTS] = text.encode()
    node[A_SIZE] = len(node[A_CONTENTS])


def main(src, dst):
    with open(src, "rb") as f:
        tree = pickle.load(f)

    # --- identidad del sistema (Debian 12, coherente con el kernel y el banner SSH de Cowrie)
    write(tree, "/etc/hostname", HOSTNAME + "\n")
    os_release = (
        'PRETTY_NAME="Debian GNU/Linux 12 (bookworm)"\nNAME="Debian GNU/Linux"\nVERSION_ID="12"\n'
        'VERSION="12 (bookworm)"\nVERSION_CODENAME=bookworm\nID=debian\n'
        'HOME_URL="https://www.debian.org/"\nSUPPORT_URL="https://www.debian.org/support"\n'
        'BUG_REPORT_URL="https://bugs.debian.org/"\n'
    )
    write(tree, "/usr/lib/os-release", os_release)
    write(tree, "/etc/os-release", os_release)
    write(tree, "/etc/debian_version", "12.8\n")
    banner = (
        "\n*****************************************************************\n"
        "*  IBERTEX LOGISTICA - Servidor de intercambio con transportistas *\n"
        "*  Acceso restringido a personal y socios autorizados.            *\n"
        "*  Toda la actividad queda registrada.                            *\n"
        "*****************************************************************\n\n"
    )
    write(tree, "/etc/motd", banner)
    write(tree, "/etc/issue.net", "Ibertex Logistica - acceso restringido\n")

    # --- usuarios: fuera «phil», dentro ibxadmin (1000) y la cuenta SFTP transportes (1001)
    edit(tree, "/etc/passwd", lambda t: t.replace(
        "phil:x:1000:1000:Phil California,,,:/home/phil:/bin/bash",
        "ibxadmin:x:1000:1000:Administrador Ibertex,,,:/home/ibxadmin:/bin/bash\n"
        "transportes:x:1001:1001:SFTP transportistas,,,:/srv/sftp/transportes:/usr/sbin/nologin"))
    edit(tree, "/etc/shadow", lambda t: t.replace("phil:", "ibxadmin:", 1).rstrip("\n")
         + "\ntransportes:!:20412:0:99999:7:::\n")
    edit(tree, "/etc/group", lambda t: "\n".join(
        line for line in t.replace(":phil", ":ibxadmin").replace("phil:x:1000:", "ibxadmin:x:1000:")
        .replace("sudo:x:27:", "sudo:x:27:ibxadmin").splitlines()
        if not line.startswith("vboxsf:")) + "\nsftpusers:x:1001:transportes\n")

    home = find(tree, "/home")
    home[A_CONTENTS] = [c for c in home[A_CONTENTS] if c[A_NAME] != "phil"]
    mkdir(tree, "/home/ibxadmin", 1000, 1000, 0o750)
    write(tree, "/home/ibxadmin/.bash_history",
          "sudo systemctl status ssh\n"
          "ls -la /srv/sftp/transportes/entregas\n"
          "sudo tail -n 50 /var/log/auth.log\n"
          "cat ~/notas_backup.txt\n"
          "rsync -av /srv/sftp/transportes/ backup@10.20.0.15:/backups/sftp/\n"
          "sudo apt update && sudo apt upgrade -y\n", 1000, 1000, 0o600)
    # Cebo: credenciales falsas. Si alguien hace cat de este fichero, queda en el log.
    write(tree, "/home/ibxadmin/notas_backup.txt",
          "Copias del SFTP -> servidor de backup interno\n"
          "host: 10.20.0.15  usuario: backup  clave: Ibx-Bkp-2026!\n"
          "ERP (consulta de envios): https://erp.ibertex.local  usuario: sftp_sync\n", 1000, 1000, 0o600)

    # --- zona SFTP de los transportistas
    mkdir(tree, "/srv/sftp/transportes/entregas", 1001, 1001, 0o750)
    mkdir(tree, "/srv/sftp/transportes/recogidas", 1001, 1001, 0o750)
    write(tree, "/srv/sftp/transportes/LEEME.txt",
          "Depositad los albaranes en entregas/ con el formato envios_AAAA-MM.csv.\n"
          "Dudas: soporte.sftp@ibertex.example\n", 1001, 1001)
    rows = ["id_envio;fecha;origen;destino;transportista;bultos;estado"]
    for i, (o, d, t) in enumerate([("Sevilla", "Madrid", "TransSur"), ("Sevilla", "Valencia", "LogiLevante"),
                                   ("Madrid", "Bilbao", "NorteCargo"), ("Sevilla", "Lisboa", "IberRoute")]):
        rows.append(f"IBX-26-{4101 + i};2026-12-0{i + 1};{o};{d};{t};{3 + i};entregado")
    write(tree, "/srv/sftp/transportes/entregas/envios_2026-12.csv", "\n".join(rows) + "\n", 1001, 1001)

    with open(dst, "wb") as f:
        pickle.dump(tree, f)
    print(f"fs.pickle de Ibertex generado en {dst} (hostname {HOSTNAME})")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
