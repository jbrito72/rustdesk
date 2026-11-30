# Build personal de RustDesk

Fork de `rustdesk/rustdesk` para uso propio (reemplazo de AnyDesk).
Branch de trabajo: `custom` = tag upstream + parches mínimos.

## Qué cambia respecto a upstream
- `.github/workflows/flutter-build.yml`: apagados Android, iOS, Linux, Sciter, SBOM,
  firma/metadata; solo quedan **Windows x64** y **macOS arm64**. El recorte lo hace
  `.github/custom/trim_workflow.py` (se re-ejecuta en cada update).
- `.github/workflows/custom-build.yml`: disparador manual.
- Mac: paso extra que firma ad-hoc la app (`.github/custom/sign-adhoc.sh`). Sin él, la app
  aborta al abrir: `FlutterMacOS.framework` viene firmado por Flutter (otro Team ID) y
  `Contents/MacOS/service` se agrega después de firmar. No usar `--options runtime` con
  firma ad-hoc (reactiva library validation y vuelve a fallar).
- Servidor propio: host y llave pública se hornean en el cliente justo antes de compilar
  (`.github/custom/apply_server.py`, porque la constante vive en el submódulo `hbb_common`).
  Los valores salen de las *variables* del repo `RD_SERVER_HOST` y `RD_SERVER_KEY`
  (Settings > Secrets and variables > Actions > Variables). Si faltan, el build FALLA
  en vez de caer a los servidores públicos.
  Cambiar de servidor = `gh variable set RD_SERVER_HOST --body nuevo.dominio.com` y recompilar.
- Actualizaciones: `do_check_software_update` apagado (`patches/10-disable-update-check.patch`),
  el cliente nunca consulta ni se reemplaza por el oficial.

## Compilar
```sh
gh workflow run custom-build.yml -f tag=custom-1.5.3
gh run watch            # ~40-60 min
gh release download custom-1.5.3 -D ~/Downloads/rustdesk-build
```
Salida: `rustdesk-<ver>-aarch64.dmg` (Mac), `rustdesk-<ver>-x86_64.exe` (instalador
portable) y `.msi` (Windows).

## Instalar sin firma
- **Mac**: arrastrar a /Applications y `xattr -cr /Applications/RustDesk.app`.
  Luego dar permisos en Ajustes > Privacidad: Accesibilidad, Grabación de pantalla,
  Acceso total al disco (según uso). Al ser firma ad-hoc, macOS trata cada versión nueva
  como app distinta: hay que volver a conceder esos permisos tras cada update
  (quitar el RustDesk viejo de la lista y agregar el nuevo).
- **Windows**: SmartScreen avisa "editor desconocido" > Más información > Ejecutar de todos modos.

## Actualizar a un release nuevo de upstream
```sh
.github/custom/update.sh 1.5.4
git push --force-with-lease origin custom
gh workflow run custom-build.yml -f tag=custom-1.5.4
```
Parches propios (ej. servidor fijo, cambios de UI): guardarlos como
`.github/custom/patches/NN-nombre.patch` (`git diff > ...`); `update.sh` los re-aplica.

## Panel de administración (opcional, ya desplegado)
`deploy/panel/` trae el panel comunitario `rustdesk-api-server-pro` endurecido (imagen propia, nginx con
límites, administrador solo por túnel SSH). Ver `deploy/panel/README.md`. Para que los clientes reporten a
ese panel hay que definir la variable del repo `RD_API_URL` (https://host, sin ruta) y recompilar:
`gh variable set RD_API_URL --body https://<host-del-panel> -R jbrito72/rustdesk`.
Sin esa variable los clientes no envían nada a ningún lado (la API por defecto es la pública de RustDesk y
el cliente omite la sincronización con ella).

## Notas
- El updater interno de RustDesk apunta a releases oficiales. No actualizar desde la app;
  usar este flujo.
- Licencia AGPL-3.0 (igual que upstream).
