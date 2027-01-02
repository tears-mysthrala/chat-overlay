# Operación local y preparación de publicación

## Arranque, parada y actualización

Usar Compose para la demo local o construir `docker build -t chat-overlay:<revision> .`. No publicar el puerto en interfaces externas antes de superar los gates. La demo puede montar configuración de solo lectura; el backend JSON con mutaciones necesita un directorio privado escribible y no debe confirmar cambios si falla la persistencia (#56). No hay volumen de historial persistente de chats. `/health/live` confirma listener y `/health/ready` comprueba disponibilidad local: no certifica conectividad upstream.

La imagen corre como UID/GID 65532. Compose elimina capacidades, impide nuevos privilegios, limita CPU a 2, memoria a 1 GiB y PID a 128, monta raíz de solo lectura y `/tmp` acotado. Desactiva distribución Erlang y vuelcos de crash a disco. La VM tiene dos schedulers y límites explícitos de procesos/puertos. No montar socket Docker, directorios del host o credenciales de otras aplicaciones.

Para actualizar: conservar configuración y referencias secretas fuera de Git, construir y probar un nuevo digest, comparar SBOM/avisos, detener la instancia anterior y arrancar la nueva con los mismos límites. Rotar tokens cambiando el entorno o regenerando en caliente desde el panel; no imprimirlos ni pasarlos como argumentos de CLI.

En la instalación separada, comprobar el [protocolo mTLS](custodian-protocol.md), la vigencia de certificados y las redes autorizadas. El frente no recibe la clave maestra ni credenciales de DB, OAuth o almacenamiento. El custodio selecciona [PostgreSQL](postgres-storage.md). Revisar TLS, cabeceras, buffering y logs en cada salto con datos sintéticos. El [corte de octubre](workflows/deployment/runs/2026-10-08-custodian-cutover-ui.md) solo acredita las comprobaciones allí descritas.

### Rollback de imagen y datos

El procedimiento siguiente trata el documento de perfiles. Para PostgreSQL, coordinar antes la parada de escritores, exportación y restauración según el [procedimiento de migración](postgres-storage.md). Conciliar también el inventario con los bytes y las revocaciones posteriores.

Antes de actualizar, registrar el digest aprobado de la imagen anterior y respaldar
el documento y su clave mediante [recuperación](recovery.md). Si falla la candidata:

1. Detener la instancia y sus escritores; conservar una copia del estado vigente.
2. Verificar que el loader del binario anterior admite el documento vigente. Los
   loaders previos al inventario R2 rechazan `media_objects`: no quitar ese campo
   sin conciliar objetos, reservas y cambios posteriores al backup. Si no se puede
   producir un documento compatible sin perder decisiones, mantener el servicio
   detenido y preparar reparación; el rollback automático queda bloqueado.
3. Preparar en una ruta nueva el documento compatible y su clave, con permisos
   privados. Validar offline con el binario anterior antes de arrancarlo.
4. En la configuración Compose de la instalación, fijar `image` al digest anterior
   (`registro/imagen@sha256:...`) y usar `docker compose up -d --no-build --force-recreate`.
   Mantener límites, secretos y montaje del directorio persistente aprobados; no
   usar el comando de copia efímera de la demo para una instancia real.
5. Verificar live/ready, autorización y reconexión OBS. Readiness no prueba upstream.
   No restaurar un backup antiguo sobre refresh tokens o permisos más recientes.

Este procedimiento requiere una ventana autorizada; no se ha ejecutado contra
producción. La herramienta de recuperación prepara archivos, no selecciona imágenes.

## Acceso, Capability Tokens y observabilidad

El operador debe mantener TLS, proxy sin buffering SSE, segmentación y límites de conexión/rate a la entrada. Las IP reenviadas no son identidad. No registrar contenido de chat, credenciales, cookies ni URLs con capabilities/firmas, tampoco sus prefijos; los estados públicos omiten detalles de credenciales y errores upstream. Los mensajes de chat se retienen hasta 30 minutos/100 por perfil en RAM.

- **Capability Tokens para OBS**: Las URLs de overlay `/overlay/:handle?token=<token>` y de eventos `/events/:handle?token=<token>&view=overlay` exigen el capability cuando el perfil lo tiene configurado; la compatibilidad con perfiles sin hash no implica privacidad. El valor generado tiene 32 bytes URL-safe.
- **Revocación en caliente**. Al regenerar desde el panel, sustituir el enlace en OBS. Comprobar el cierre del SSE de overlay abierto, el rechazo 401 al reconectar con la URL anterior y el acceso con la nueva. Borrar un perfil desconecta también al lector. Cerrar sesión y revocar permisos upstream son operaciones distintas.
- **Panel de Creador**: Accesible en `/`. Proporciona gestión de tokens con aviso previo de revocación, botón de copia rápida, configuración de alertas multimedia y reproductor de prueba de sonido integrado.

## Multimedia local, R2 y URL externas

Con `MEDIA_STORAGE=local`, el servidor retransmite la subida al coordinador privado. El límite global local por defecto es 256 MiB (`MEDIA_LOCAL_MAX_BYTES`). Revisar también el espacio de disco y la [aceptación local](workflows/deployment/runs/2026-10-09-local-media-acceptance.md).

El selector por defecto es `r2`. Configurarlo requiere separar las credenciales de cuarentena (`R2_QUARANTINE_BUCKET`, `R2_QUARANTINE_ACCESS_KEY_ID`, `R2_QUARANTINE_SECRET_ACCESS_KEY`) y las de salida. Consultar [cuarentena](media-quarantine.md) antes de cualquier activación. La lista siguiente solo cubre la configuración de salida.
  - `R2_ENDPOINT`: Endpoint S3 compatible de Cloudflare R2 (p. ej. `https://<account_id>.r2.cloudflarestorage.com`).
  - `R2_BUCKET`: Nombre del bucket de Cloudflare R2.
  - `R2_ACCESS_KEY_ID`: Identificador de clave de acceso SigV4.
  - `R2_SECRET_ACCESS_KEY`: Clave de acceso secreta SigV4.
  - `R2_PUBLIC_CDN`: Dominio base público del bucket o CDN (p. ej. `https://media.mysthrala.com`).
- El navegador sube el original al bucket privado con PUT firmado. El coordinador lee bytes, valida la salida y publica el resultado normalizado. Quedan por validar la cuenta R2 real, sus permisos, el coste y la limpieza efectiva.
- **Límites y restricciones de seguridad**:
  - Audios: `.mp3`, `.ogg`, `.wav`, `.webm` (máximo 2 MiB por archivo).
  - Imágenes/emojis: `.webp`, `.png`, `.gif` (máximo 512 KiB por archivo).
  - **Prohibición estricta de `.svg`**: Rechazado deterministamente por extensión declarada; no prueba el formato real ni neutraliza por sí sola XSS.
  - [MediaLedger](../lib/chat_overlay/media_ledger.ex) admite hasta 12 entradas por perfil y 128 en total al reservar. La cuota predeterminada es 10 MiB por perfil. Incluye reservas, activos y retirados pendientes de limpieza. La normalización requiere espacio adicional para la salida. No inferir el uso físico del bucket a partir de `storage_used_bytes`. Ver [inventario](media-storage.md), [#32](https://github.com/tears-mysthrala/chat-overlay/issues/32) y [#48](https://github.com/tears-mysthrala/chat-overlay/issues/48).
  - URLs externas: se comprueba HTTPS/extensión y DNS al guardarlas. El navegador resuelve de nuevo; esa comprobación no fija su destino futuro ni inspecciona bytes.

## Vulnerabilidades y gates

[SECURITY.md](../SECURITY.md) identifica el canal privado real y a Kalista como responsable. Conservar versión/digest, alcance y evidencia sin secretos; reproducir en aislamiento, corregir y repetir pruebas. El responsable decide distribución, comunicaciones y cualquier obligación de notificación; verificar normativa vigente al activar un incidente. No hacer notificaciones automáticas a terceros.

Registro histórico de #21 (30-09-2026; no repetido sobre la candidata actual): gates de seguridad de imagen y SBOM validados en verde (Grype 0 vulnerabilidades, OpenVEX aprobado por Kalista, Hex audit limpio), ExUnit 110/110 pruebas PASS, carga sintética REL-08 (p95 49 ms; la prueba extendida de 24 horas permanece pendiente antes de una distribución pública general, documentada en [verificación](verification.md)), validación en vivo de Twitch y YouTube, validación en vivo automatizada en OBS Studio 32.2.2 en los 5 estados de capability tokens y canal alfa transparente, y CSP estricta autorizando hash de estilos de OBS sin relajar a `unsafe-inline`. Todo despliegue a producción o publicación externa permanece sujeto a autorización expresa de Kalista.

## Gates vigentes de F2

Consultar [verificación por candidata](verification.md), [recuperación](recovery.md)
y [deuda #55](https://github.com/tears-mysthrala/chat-overlay/issues/55).
La [aceptación de SEC-13](workflows/deployment/runs/2026-10-09-persistence-acceptance.md) se registró el 09-10-2026. Siguen abiertos SEC-17 (#49), eliminación integral (#48), revisión ASVS (#42), navegador y OBS (#43), proxy y CSP (#39/#69) y operación continua (#38). La evidencia histórica no autoriza publicar.
