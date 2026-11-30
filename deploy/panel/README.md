# Panel de administración para RustDesk (API comunitaria)

Despliegue endurecido de [lantongxue/rustdesk-api-server-pro](https://github.com/lantongxue/rustdesk-api-server-pro)
(API + panel web para el servidor RustDesk gratuito: equipos, usuarios, libreta de direcciones, auditoría).

Fijado al commit revisado `749b84fac1eb22e1278f3453dd9c02f2eac896a4` (23-sep-2026).
Hallazgos de la revisión y mitigaciones: ver abajo.

## Arquitectura

```
cliente RustDesk ──HTTPS──> nginx (:443, solo /api/, límites de tasa) ──> 127.0.0.1:21114 (contenedor rd-panel)
administrador ──túnel SSH──────────────────────────────────────────────> 127.0.0.1:21114  (interfaz web completa)
```

- El contenedor solo publica en `127.0.0.1`; nunca queda en `0.0.0.0` (Docker se salta UFW con `-p`, por eso loopback).
- nginx es proxy compartido: este vhost usa `server_name` explícito y **nunca** `default_server`.
  `nginx-default-reject.conf` cierra la conexión (444 / handshake rechazado) para cualquier host no servido.
- Todo lo que no es `/api/` responde 404 por fuera, incluidos `/` y `/admin/`.

## Operación

```sh
# Entrar al panel (el filtrado por MAC no existe en Internet; la llave SSH es "este equipo")
ssh -N -L 8080:127.0.0.1:21114 contabo-sami      # luego abrir http://localhost:8080
# usuario/clave inicial: en el servidor, `sudo cat /opt/rustdesk-api/admin-credentials.txt`
# -> guardarla en el gestor de contraseñas y BORRAR ese archivo.
```

- Crear usuarios para la libreta/login de clientes: desde el panel, o
  `sudo docker exec rd-panel /app/panel user add <usuario> <clave> [--admin]`.
- No usar "guardar contraseña en la libreta" en los clientes: la base la guarda en texto plano.
- La auditoría **no es prueba confiable**: los endpoints heartbeat/sysinfo/audit no tienen autenticación
  (así es el protocolo) y cualquiera que llegue a `/api` puede falsificar registros.
- Logs: `sudo docker logs rd-panel`. Estado: `sudo docker stats --no-stream rd-panel`.

## Construir y desplegar una versión nueva

```sh
cd deploy/panel
docker buildx build --platform linux/amd64 -t rd-panel:<ref7> --load .
docker save rd-panel:<ref7> | gzip | ssh contabo-sami 'sudo docker load'
# en el servidor: cambiar PANEL_TAG en /opt/rustdesk-api/.env y
cd /opt/rustdesk-api && sudo docker compose up -d
```

Para subir de commit: cambiar `PANEL_REF` en el `Dockerfile`, **revisar el diff del código**, y volver a
correr `govulncheck` sobre el binario (en un contenedor `golang`, `-mode=binary`). `gomod/` trae los
módulos de Go ya subidos a versiones sin vulnerabilidades conocidas (un `go get -u ./...` masivo rompe
`iris`/`carbon`; se subieron solo los módulos afectados).

## Respaldo

`/opt/rustdesk-api/data/` (`server.db` + `server.yaml` con la clave de firma). Es sensible: respaldar siempre
cifrado. `server.db` está en modo journal normal (no WAL) y recibe escrituras cada pocos segundos
(heartbeats): **no copiarlo en caliente con `cp`**; usar `sqlite3 server.db ".backup /ruta/copia.db"`
o parar el contenedor unos segundos.

## Parches y diferencias frente a la imagen oficial

- Fuente fijada a un commit; imágenes base fijadas a versión menor; `pnpm install --frozen-lockfile`.
- Módulos de Go actualizados (`gomod/`): `govulncheck -mode=binary` limpio.
- `patches/backend/0001`: el manejador 404 ya no vuelca cabeceras (token `Authorization`) ni cuerpo a los logs.
- `patches/frontend/0002`: idioma por defecto en inglés y mensajes de validación del login (venían en chino sin traducir).
- `TZ=America/Guayaquil` en el compose: debe coincidir con `db.timeZone`. Sin eso el token del administrador se
  considera caducado al instante (el panel guarda horas en la zona configurada pero compara con el reloj UTC del
  contenedor) y todo `/admin` responde 401 tras iniciar sesión.
- Sin root (uid 10001), sistema de archivos de solo lectura, `cap_drop: ALL`, 256 MB / 0,5 CPU.
- `server.yaml` con `showSql: false`, `printRequestLog: false`, `debugMode: false`, zona horaria America/Guayaquil.
- No definir nunca la variable `E2E_SKIP_CAPTCHA` (apaga el CAPTCHA del administrador).

## Hallazgos de la revisión (no corregidos por el parche)

| Gravedad | Hallazgo | Mitigación aplicada |
|---|---|---|
| Media | heartbeat/sysinfo/audit sin autenticación: equipos y auditoría falsificables, spam en la base | nginx: 30 req/s por IP, cuerpo máx. 256 KB (2 MB en `/api/`) |
| Media | `/api/login` sin límite de intentos; la verificación 2FA no caduca | nginx: 6 intentos/min por IP en `/api/login` (429) |
| Media | La libreta guarda `hash`/`password` de los equipos en texto plano | No usar esa función; carpeta de datos 700; respaldos cifrados |
| Baja | `server.yaml` lo escribe el binario con 0755 | carpeta `data` 700 y propietario 10001 |
