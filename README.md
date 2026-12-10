# Ibertex · Laboratorio de Honeypots y Deception con IA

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
- **Ollama:** ejecución local de modelos de lenguaje.
- **Qwen 2.5 3B:** modelo utilizado por Galah para generar respuestas.
- **Linux/Kali Linux:** sistema operativo del entorno de laboratorio.

### Distribución de puertos

Los servicios se publican en los siguientes puertos del equipo anfitrión:

| Servicio | Puerto del anfitrión | Puerto del contenedor |
|---|---:|---:|
| Cowrie SSH | 2222 | 2222 |
| Cowrie Telnet | 2223 | 2223 |
| OpenCanary FTP | 21 | 21 |
| OpenCanary HTTP | 80 | 80 |
| Beelzebub SSH | 2224 | 22 |
| Beelzebub HTTP | 8082 | 80 |
| Galah HTTP | 8083 | 8080 |

Los contenedores se conectan a una red Docker de tipo bridge denominada `ibertex-dmz`.

## 3. Requisitos previos

Antes de desplegar el laboratorio es necesario disponer de:

- Una distribución Linux compatible (por ejemplo, Kali Linux).
- Docker Engine.
- Docker Compose v2.
- Git.
- Conexión a Internet durante la descarga y construcción inicial de las imágenes.
- Ollama instalado en el equipo anfitrión.
- El modelo `qwen2.5:3b` descargado en Ollama.

### Instalar Docker

En sistemas Debian y derivados, Docker debe estar instalado y su servicio debe encontrarse activo.

Comprobar la instalación:

```bash
docker --version
docker compose version
```

Comprobar que Docker está funcionando:

```bash
sudo systemctl status docker
```

## 4. Preparación de Ollama

Galah utiliza Ollama como proveedor de inteligencia artificial. El modelo se ejecuta localmente, evitando depender de una API externa.

Instalar Ollama siguiendo las instrucciones oficiales:

https://ollama.com/download

Descargar el modelo:

```bash
ollama pull qwen2.5:3b
```

Comprobar que está disponible:

```bash
ollama list
```

### Permitir el acceso desde Docker

Para que Galah pueda comunicarse con Ollama, este debe aceptar conexiones procedentes de la red Docker.

En sistemas Linux con Ollama gestionado mediante systemd, se puede configurar el servicio para escuchar en todas las interfaces:

```bash
sudo systemctl edit ollama
```

Añadir:

```ini
[Service]
Environment="OLLAMA_HOST=0.0.0.0:11434"
```

Aplicar los cambios:

```bash
sudo systemctl daemon-reload
sudo systemctl restart ollama
```

Comprobar que Ollama responde:

```bash
curl http://127.0.0.1:11434/api/tags
```

**Importante:** la dirección utilizada por Galah debe ser accesible desde la red Docker. En esta configuración se utiliza la puerta de enlace `172.25.0.1`, por lo que la URL es:

```text
http://172.25.0.1:11434
```

Si cambia la configuración de la red Docker, habrá que comprobar de nuevo su puerta de enlace.

## 5. Estructura del proyecto

La estructura principal del repositorio es la siguiente:

```text
MOD2-T7/
├── docker-compose.yml
├── README.md
│
├── config/
│   └── opencanary.conf
│
├── logs/
│   ├── cowrie/
│   ├── opencanary/
│   ├── beelzebub/
│   └── galah/
│
├── opencanary-src/
│
├── beelzebub/
│   ├── src/
│   ├── configurations/
│   └── state/
│
└── galah/
    ├── cmd/
    ├── config/
    │   ├── config.yaml
    │   └── config-lab.yaml
    ├── data/
    ├── Dockerfile
    ├── go.mod
    └── ...
```

Los directorios `logs/` permiten conservar los registros generados por los honeypots fuera de los contenedores.

Las configuraciones de laboratorio se mantienen separadas de los archivos originales de los repositorios descargados, cuando corresponde.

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

## 7. Pruebas de funcionamiento

Una vez desplegado el laboratorio, se pueden realizar pruebas de conexión desde el equipo anfitrión.

### Cowrie

Probar la conexión SSH:

```bash
ssh -p 2222 root@127.0.0.1
```

### OpenCanary

Comprobar el servicio HTTP:

```bash
curl -i http://127.0.0.1/
```

También se puede comprobar el puerto FTP:

```bash
nc -v 127.0.0.1 21
```

### Beelzebub

Comprobar el servicio web:

```bash
curl -i http://127.0.0.1:8082/
```

Probar el servicio SSH:

```bash
ssh -p 2224 root@127.0.0.1
```

### Galah

Comprobar el servicio HTTP:

```bash
curl -i http://127.0.0.1:8083/
```

Probar una ruta habitual de WordPress:

```bash
curl -i http://127.0.0.1:8083/wp-login.php
```

Galah analiza las peticiones HTTP y utiliza el modelo Qwen 2.5 3B para generar respuestas dinámicas. La generación puede tardar algunos segundos, especialmente cuando el modelo se ejecuta únicamente mediante CPU.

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
- Proteger el acceso al servicio Ollama, especialmente cuando escucha en `0.0.0.0`.
- No utilizar el laboratorio para interactuar con sistemas ajenos sin autorización.

---

**Proyecto académico: T7 · Honeypots y Deception con IA — Ibertex**
