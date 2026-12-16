# Ibertex · Laboratorio de Honeypots y Deception con IA

## Inicio rápido

```bash
git clone https://github.com/TheVaultBoy16/MOD2-T7.git
cd MOD2-T7
./lab.sh
```

`lab.sh` abre un menú para comprobar los requisitos, desplegar el laboratorio, lanzar las pruebas (escaneo, interacciones, detecciones), abrir sesiones manuales contra cada honeypot y generar el informe de resultados. La opción **12 · Demostración completa** lo ejecuta todo seguido.

Cada opción también se puede lanzar directamente, por ejemplo `./lab.sh desplegar`, `./lab.sh demo` o `./lab.sh informe` (lista completa: `./lab.sh ayuda`).

## 1. Descripción del proyecto

Este proyecto desarrolla un laboratorio de ciberseguridad para la empresa ficticia **Ibertex**, cuyo objetivo es desplegar y analizar diferentes tecnologías de *honeypots* dentro de una infraestructura de red simulada.

Un honeypot es un sistema diseñado para atraer y registrar actividad potencialmente maliciosa, simulando servicios, aplicaciones o sistemas vulnerables. Su finalidad es recopilar información sobre los comportamientos de los atacantes, las técnicas que utilizan y los recursos que intentan descubrir o explotar.

El laboratorio permite comparar honeypots tradicionales con soluciones que incorporan modelos de lenguaje (LLM), estudiando las diferencias entre respuestas predefinidas y respuestas generadas dinámicamente mediante inteligencia artificial.

La infraestructura se despliega mediante **Docker Compose**, lo que permite centralizar la configuración y ejecutar los distintos servicios desde un único archivo.

## 2. Arquitectura del laboratorio

El laboratorio está compuesto por cuatro honeypots:

| Honeypot | Tipo | Función |
|---|---|---|
| Cowrie | Tradicional | Simulación de servicios SSH y Telnet. Registra conexiones e interacciones de los usuarios. |
| OpenCanary | Tradicional | Simulación de distintos servicios de red para detectar escaneos y conexiones sospechosas. |
| Beelzebub | Basado en LLM | Emulación de servicios como SSH y HTTP mediante configuraciones que simulan sistemas y aplicaciones. |
| Galah | Basado en LLM | Honeypot web que utiliza un modelo de lenguaje para generar respuestas HTTP dinámicas a las peticiones recibidas. |

### Tecnologías utilizadas

- **Docker y Docker Compose:** despliegue y gestión de los contenedores.
- **Ollama (en contenedor):** ejecución local de modelos de lenguaje.
- **Qwen 2.5 3B:** modelo que usan Galah y Beelzebub para generar respuestas.
- **Linux/Kali Linux:** sistema operativo del entorno de laboratorio.

### Direccionamiento de la DMZ

Todos los equipos están en la red `ibertex-dmz` (172.25.0.0/24) con IP fija. Los honeypots basados en LLM llegan a Ollama por una segunda red interna, `ibertex-llm`, sin salida a Internet.

| Equipo | IP DMZ | Servicios en la DMZ | Publicado en el anfitrión (solo 127.0.0.1) |
|---|---|---|---|
| Cowrie | 172.25.0.11 | SSH 2222, Telnet 2223 | 2222, 2223 |
| OpenCanary | 172.25.0.12 | FTP 21, SSH 22, Telnet 23, HTTP 80, HTTPS 443, MySQL 3306, Redis 6379, MongoDB 27017 | 2121→21, 8081→80 |
| Beelzebub | 172.25.0.13 | SSH 22 (LLM), HTTP 80 (WordPress estático) | 2224→22, 8082→80 |
| Galah | 172.25.0.14 | HTTP 8080 (LLM) | 8083→8080 |
| Atacante (Kali) | 172.25.0.100 | — | — |
| Ollama | — (172.26.0.10 en `ibertex-llm`) | API 11434 | no publicado |

Los puertos solo se publican en `127.0.0.1`, de modo que el laboratorio no es accesible desde la red de la universidad.

## 3. Requisitos previos

El laboratorio solo depende de Docker; no hay que instalar nada más en el anfitrión. Si falta Docker Engine o el plugin de Compose, la opción **1 · Requisitos** (y también **Desplegar**) ofrece instalarlos con `sudo`: Docker con el [script oficial](https://get.docker.com) (o el paquete de la distribución en Arch y openSUSE) y Compose con el paquete `docker-compose-plugin` o, si no existe, el binario oficial v2.32.4. También detecta si el servicio está parado o si el usuario no está en el grupo `docker`. Docker Desktop no está probado; en WSL2 usad Docker Engine dentro de la distribución.

| Requisito | Mínimo |
|---|---|
| Sistema operativo | Linux con Docker (cualquier distribución) |
| Docker Engine | 24 o superior, con BuildKit (activo por defecto) |
| Docker Compose | v2.17 o superior (por `dockerfile_inline` y los contextos Git) |
| RAM disponible para Docker | 8 GB (el modelo `qwen2.5:3b` corre en CPU) |
| Disco | ~10 GB (imágenes + modelo) |
| Arquitectura | x86_64 o arm64 |
| Red | Acceso a Internet en el primer despliegue (imágenes, código y modelo) |

**GPU (opcional, recomendada).** Beelzebub y Galah generan sus respuestas con un LLM. Con CPU cada respuesta tarda entre 5 y 60 s; con GPU, 1-2 s. Al elegir **Desplegar**, `lab.sh` pregunta GPU o CPU y, si se elige GPU:

| Gráfica | Qué hace `lab.sh` |
|---|---|
| NVIDIA | Comprueba el driver (`nvidia-smi`). Si falta [nvidia-container-toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html), ofrece instalarlo (apt, dnf, zypper o pacman, con `sudo`) y verifica que un contenedor ve la GPU. Usa `docker-compose.nvidia.yml`. |
| AMD | Comprueba que existe `/dev/kfd` (driver `amdgpu`, de serie en kernels recientes). No hay que instalar ROCm: lo trae la imagen `ollama/ollama:rocm`. Usa `docker-compose.amd.yml`. |
| Intel u otra | Ollama no la acelera dentro de Docker: CPU. |

El driver de la gráfica no se instala automáticamente (requiere reinicio y depende del equipo); si falta, `lab.sh` lo indica y sigue con CPU. La elección se guarda en `.lab.env` y se puede forzar con `LAB_GPU=cpu|nvidia|amd ./lab.sh`. Con tarjetas AMD que ROCm no soporta oficialmente, exportad `HSA_OVERRIDE_GFX_VERSION` (por ejemplo `10.3.0` para RDNA2).

**Versiones fijadas.** Todas las imágenes de Docker están fijadas por digest (las del 10/12/2026), el código de OpenCanary, Beelzebub y Galah por commit y OpenCanary en la versión 0.9.10 de PyPI, de modo que un despliegue futuro construye lo mismo que se probó. Lo único que no se puede fijar son los paquetes de `apt` del contenedor atacante, porque Kali es una distribución *rolling*.

Compose descarga OpenCanary, Beelzebub y Galah en un commit fijo y el servicio `ollama-init` descarga el modelo; no hay que clonar nada más ni instalar Ollama.

Si las subredes 172.25.0.0/24 o 172.26.0.0/24 ya se usan en vuestro equipo, el despliegue fallará al crear las redes: comprobadlo con `docker network ls` y `ip route`.

## 4. Configuración

| Fichero | Contenido |
|---|---|
| `config/opencanary.conf` | Servicios simulados por OpenCanary |
| `beelzebub/configurations/services/ssh-22.yaml` | SSH de Beelzebub atendido por el LLM (plugin `LLMHoneypot`) |
| `beelzebub/configurations/services/http-80.yaml` | WordPress estático de Beelzebub |
| `config/galah/config-lab.yaml` | Prompts y puertos de Galah adaptados a Ibertex |
| `config/ollama/Modelfile` | Modelo del laboratorio `ibertex-llm`: `qwen2.5:3b` con límite de tokens por respuesta y penalización por repetición |

## 5. Estructura del proyecto

```text
MOD2-T7/
├── lab.sh                # menú del laboratorio
├── check.sh              # comprobación automática
├── docker-compose.yml
├── config/
│   ├── opencanary.conf
│   └── galah/config-lab.yaml
├── beelzebub/
│   ├── configurations/
│   └── state/
├── attacker/
│   ├── Dockerfile
│   └── scripts/          # 01_scan.sh, 02_interact.sh, 03_detections.py, 04_report.py
├── logs/                 # generado al desplegar (no se versiona)
└── results/              # salidas del atacante (no se versiona)
```

## 6. Despliegue del laboratorio

Una vez preparados los requisitos y la configuración, se puede desplegar toda la infraestructura desde el directorio raíz del proyecto.

### 6.1. Construir y arrancar los contenedores

Ejecutar:

```bash
docker compose up -d --build
```

Este comando construye las imágenes que lo necesitan y arranca los servicios en segundo plano.

La primera ejecución puede tardar más tiempo debido a la descarga de imágenes y dependencias.

### 6.2. Comprobar el estado de los servicios

Comprobación automática de contenedores, puertos, modelo y logs:

```bash
./check.sh
```

Comprobación manual:

```bash
docker compose ps
```

También se pueden consultar los contenedores activos:

```bash
docker ps
```

### 6.3. Consultar los registros

Para consultar los registros de todos los servicios:

```bash
docker compose logs
```

Para seguir los registros de un honeypot concreto:

```bash
docker compose logs -f cowrie
docker compose logs -f opencanary
docker compose logs -f beelzebub
docker compose logs -f galah
```

### 6.4. Detener el laboratorio

Para detener y eliminar los contenedores y la red creada por Compose:

```bash
docker compose down
```

Los directorios montados desde el anfitrión, como `logs/`, mantienen sus archivos.

Para reconstruir las imágenes después de modificar su configuración:

```bash
docker compose up -d --build
```

## 7. Pruebas

Todas las pruebas se lanzan desde el contenedor atacante (172.25.0.100), dentro de la DMZ, como en el incidente de Ibertex. Desde el menú o directamente:

| Opción del menú | Orden directa | Qué hace | Resultado en `results/` |
|---|---|---|---|
| 4 · Escaneo | `./lab.sh escanear` | nmap: descubrimiento, servicios y todos los puertos | `scan_<fecha>/` |
| 5 · Interacciones | `./lab.sh interactuar` | Mismas órdenes SSH y rutas HTTP contra cada honeypot, con tiempos | `interact_<fecha>/ssh.jsonl`, `http.jsonl` |
| 6 · Detecciones | `./lab.sh detecciones` | Qué registró cada honeypot desde la IP del atacante y alertas: cebo leído, credenciales del cebo reutilizadas, firma de nmap | `detections_<fecha>.json` |
| 7 · Recursos | `./lab.sh recursos` | CPU y memoria de cada contenedor | `stats_<fecha>.json` |
| 8 · Informe | `./lab.sh informe` | Junta lo anterior en un Markdown | `informe_<fecha>.md` |
| 11 · Variabilidad | `./lab.sh variabilidad` | Repite la batería N veces y compara qué cambia entre ejecuciones (uid, kernel, hostname…) | `variabilidad_<fecha>.md` |
| 9 · Sesión manual | — | SSH/Telnet/HTTP interactivo contra cada honeypot | — |

**Cowrie de fábrica frente a Cowrie de Ibertex.** Por defecto Cowrie simula `ibx-dmz-sftp01`, el servidor SFTP de Ibertex con los transportistas (`cowrie/customize_fs.py`): Debian 12, administrador `ibxadmin`, cuenta `transportes`, ficheros de envíos y un fichero cebo con credenciales falsas. Para medir la configuración de fábrica (hostname `svr04`, usuario `phil`), desplegad con `LAB_COWRIE=fabrica ./lab.sh`.

Credenciales para las pruebas manuales: usuario `root`, contraseña `Ibertex2026` (la aceptan Cowrie y Beelzebub; Cowrie rechaza `root/root` a propósito).

## 8. Recopilación de evidencias

Los registros generados por los honeypots se almacenan en los directorios locales:

| Honeypot | Directorio de registros |
|---|---|
| Cowrie | `logs/cowrie/` |
| OpenCanary | `logs/opencanary/` |
| Beelzebub | `logs/beelzebub/` |
| Galah | `logs/galah/` |

En el caso de Galah, el registro de eventos JSON se configura mediante `--event-log-file`. También se almacena la base de datos de caché de respuestas.

Estos registros permiten estudiar, entre otros aspectos:

- Direcciones IP de origen.
- Servicios y puertos a los que se intenta acceder.
- Peticiones HTTP realizadas.
- Credenciales y comandos introducidos en los honeypots que registran esa actividad.
- Respuestas generadas por los servicios.
- Comportamiento de los modelos de lenguaje ante distintas peticiones.

## 9. Objetivos del análisis

El laboratorio permite realizar pruebas controladas para comparar las capacidades de detección y emulación de las distintas soluciones.

Se pretende analizar:

1. Qué información puede obtener un atacante mediante el reconocimiento de los servicios expuestos.
2. Qué tipos de conexiones y peticiones registran los honeypots tradicionales.
3. Cómo responden los honeypots basados en LLM ante solicitudes no contempladas previamente.
4. Las diferencias entre respuestas estáticas y respuestas generadas dinámicamente.
5. La utilidad de los registros para estudiar las técnicas y comportamientos de posibles atacantes.

## 10. Consideraciones de seguridad

Este proyecto está destinado exclusivamente a prácticas y experimentación en un entorno controlado.

Los honeypots deben desplegarse en una red aislada y no deben exponerse directamente a Internet sin medidas de protección adicionales.

En particular:

- No utilizar credenciales reales.
- No introducir información sensible en las configuraciones.
- Restringir el acceso a los puertos publicados.
- Evitar que los contenedores dispongan de acceso innecesario al sistema anfitrión.
- Ollama no se publica en el anfitrión y solo es accesible desde la red interna `ibertex-llm`.
- No utilizar el laboratorio para interactuar con sistemas ajenos sin autorización.

---

**Proyecto académico: T7 · Honeypots y Deception con IA — Ibertex**
