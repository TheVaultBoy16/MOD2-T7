# Cowrie personalizado para Ibertex: genera un fs.pickle propio a partir del de fábrica.
# La imagen de Cowrie es distroless (sin shell): los RUN van en forma exec con python3.
FROM cowrie/cowrie:latest

COPY --chown=999:999 customize_fs.py /cowrie/customize_fs.py
RUN ["python3", "/cowrie/customize_fs.py", "/cowrie/cowrie-git/src/cowrie/data/fs.pickle", "/cowrie/ibertex-fs.pickle"]
