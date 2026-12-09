
# Ibertex Logística - Honeypots y Deception con IA

## 1. Descripción

Este proyecto implementa una infraestructura de honeypots
para el escenario empresarial ficticio de Ibertex Logística.

El objetivo es desplegar diferentes sistemas señuelo en
una DMZ simulada, registrar las interacciones recibidas
y comparar honeypots tradicionales con soluciones
basadas en modelos de lenguaje (LLM).

## 2. Arquitectura

La infraestructura está formada por:

- Cowrie: honeypot SSH/Telnet.
- OpenCanary: simulación de servicios de red.
- Beelzebub: honeypot basado en LLM (ampliación).
- Galah: honeypot web basado en LLM (ampliación).

Todos los servicios se coordinan mediante Docker Compose.

## 3. Requisitos

- Linux.
- Docker Engine.
- Docker Compose v2.
- Conexión a Internet para descargar las imágenes.

## 4. Despliegue

Clonar el repositorio:

    git clone <URL_DEL_REPOSITORIO>

Entrar en el directorio:

    cd ibertex-honeypots

Construir y levantar los servicios:

    docker compose up -d --build

## 5. Comprobación

Consultar el estado:

    docker compose ps

Consultar los registros de Cowrie:

    docker compose logs -f cowrie

Consultar los registros de OpenCanary:

    docker compose logs -f opencanary

## 6. Detener la infraestructura

    docker compose down

## 7. Persistencia de datos

Los registros de actividad se almacenan en el
directorio logs/ del proyecto.

## 8. Seguridad

Los honeypots se ejecutan en una red Docker independiente.
El acceso a sus servicios debe estar restringido
al entorno de laboratorio autorizado.
