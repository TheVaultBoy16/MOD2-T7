# Cowrie personalizado para Ibertex: genera un fs.pickle propio a partir del de fábrica.
# La imagen de Cowrie es distroless (sin shell): los RUN van en forma exec con python3.
# cowrie/cowrie:latest del 10/12/2026 (Cowrie 3.1.11)
FROM cowrie/cowrie@sha256:062e773fdf1ad14ccc009126d1f777881164ed5c8f3f1a6832b345ba2d62894c

COPY --chown=999:999 customize_fs.py /cowrie/customize_fs.py
RUN ["python3", "/cowrie/customize_fs.py", "/cowrie/cowrie-git/src/cowrie/data/fs.pickle", "/cowrie/ibertex-fs.pickle"]
