# Instalación desatendida de RustDesk en Windows

`Install-RustDesk.ps1` instala RustDesk (instalador **oficial**, firmado), lo apunta al servidor propio y
deja el acceso desatendido listo. No contiene ningún servidor ni llave: se pasan como parámetros.

```powershell
.\Install-RustDesk.ps1 -Server rd.ejemplo.com -Key '<contenido de id_ed25519.pub>' -Api https://panel.ejemplo.com
```

Qué hace, en orden: comprueba red (DNS, TCP 21116/21117, API) → descarga el instalador oficial, verifica
**SHA-256** (incluido para 1.5.3) y **firma Authenticode** → `--silent-install` (servicio de Windows) →
`--option custom-rendezvous-server / key / api-server / enable-check-update N` → contraseña permanente
(aleatoria de 20 caracteres) → `--get-id` → guarda ID y contraseña en `rustdesk-<EQUIPO>.txt`, solo
Administradores/SYSTEM. **La contraseña no se imprime.** Copiarla a un gestor de contraseñas y borrar el archivo.
Se eleva a administrador por sí solo.

Opciones: `-InstallerPath` (usar un .exe local, p. ej. tu compilación; con `-AllowUnsigned`),
`-Version`/`-ExpectedSha256` (otra versión oficial), `-Password`, `-OutDir`, `-KeepUpdateCheck`,
`-SkipNetworkCheck`.

## Estado de la validación
- Sintaxis comprobada con PowerShell 7.4.2 (0 errores).
- Los comandos `--silent-install`, `--option`, `--password`, `--get-id` salen del código del cliente
  (`src/core_main.rs`), pero el script **no se ha ejecutado todavía en un Windows real**. Probarlo primero en
  una PC de pruebas: ver que el servicio `RustDesk` queda en ejecución, que la app dice "Listo" y que
  `--get-id` devuelve el ID. Si la salida de los comandos no se captura (RustDesk es una aplicación de ventana),
  el script usa una tubería como alternativa; si aun así no lee el ID, revisar `Invoke-Rd`.
- La confirmación de que el equipo quedó registrado se ve en el servidor (logs de `hbbs`) o en el panel.
