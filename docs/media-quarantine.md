# Cuarentena local — unidad B ADR0005, Refs #49

Autorización A/B del 05-10-2026: implementación y pruebas locales. Sin cuentas,
infraestructura, permisos R2, DNS, publicación, merge ni despliegue reales.

## Cadena implementada

El backend reserva entrada privada y firma PUT para el bucket de cuarentena.
No entrega URL pública del original. Content-Length, Content-Type e If-None-Match
están firmados; el navegador envía `If-None-Match: *`. El nombre de entrada es
aleatorio y el firmante privado no necesita permisos sobre el bucket público.
R2 declara soporte para [PUT condicional](https://developers.cloudflare.com/r2/api/s3/api/).
El uso concreto con la cuenta del operador sigue sin probarse.

`POST /api/media/validate` exige origen, JSON, sesión/perfil y token de la entrada.
El escritor comprueba nuevamente permiso y reserva, genera un job y reserva el
máximo de salida además del tamaño de entrada. I/O remoto queda fuera del escritor.
La finalización comprueba nuevamente autorización y permiso dentro de la mutación.
Un reporte de otro perfil, categoría, job, entrada o hash/formato inválido no activa
el archivo. Reintentar una respuesta lista no crea otra reserva ni otro decoder.

El coordinador recibe solo metadatos por HTTP autenticado en loopback. Descarga
bytes privados con destino fijo, ejecuta el decoder y verifica independientemente
estructura, tamaño y hashes. Publica solo la salida normalizada con PUT condicional,
nombre derivado de job/hash y lectura posterior que confirma los bytes exactos.
El frontend asocia el artefacto público listo, no la entrada. La salida es PNG
RGBA estático de hasta 1024x1024/512 KiB o WAV PCM16 mono 48 kHz de hasta 10 s/2 MiB.
WAV se canoniza a fmt/data, sin metadatos adicionales. No se recorta contenido
excesivo: se rechaza. Los originales nunca se copian al bucket público.

## Aislamiento y límites

Cada job usa imagen inmutable por ID, usuario 65532, rootfs readonly, sin red,
capabilities, privilegios nuevos, credenciales, datos de otros perfiles ni socket
Docker. Solo monta el archivo de entrada readonly. Salida/tmp son tmpfs privados
noexec/nosuid, 1 CPU, 256 MiB, sin swap adicional y 32 PID. El coordinador lee
en paralelo ambas salidas del cliente Docker. Limita los logs, los mensajes de
control y stderr a 64 KiB por flujo. Para los bytes normalizados aplica el
límite de cada categoría. Al detectar exceso interrumpe el cliente y rechaza el
resultado. El decoder dispone de nueve segundos y el lanzador de diez. Al terminar,
incluso por timeout, el lanzador reserva hasta cinco segundos adicionales para
retirar el contenedor. Un fallo de retirada no devuelve éxito.

El launcher es servicio confiable del operador: su acceso al daemon Docker **no**
pertenece al backend HTTP ni al contenedor que decodifica. Root/daemon/host
comprometidos quedan fuera de esta frontera. Windows ACL de staging no se acredita
como aislamiento entre administradores. No se ha desplegado este servicio.

## Configuración preparada

Backend: metadatos `R2_ENDPOINT`, `R2_BUCKET`, `R2_PUBLIC_CDN`,
`R2_QUARANTINE_BUCKET`; firmante privado `R2_QUARANTINE_ACCESS_KEY_ID` y
`R2_QUARANTINE_SECRET_ACCESS_KEY`; `MEDIA_COORDINATOR_TOKEN` aleatorio base64url
de 43–128 caracteres. Port por configuración de aplicación, por defecto 4199.
El CORS privado debe aceptar PUT y los headers Content-Type/If-None-Match del
origen permitido; esto es preparación, no un cambio aplicado a buckets reales.

Coordinador: mismo endpoint y nombres de buckets distintos, credenciales privadas
`COORD_QUARANTINE_ACCESS_KEY`/`COORD_QUARANTINE_SECRET`, y públicas
`COORD_PUBLIC_ACCESS_KEY`/`COORD_PUBLIC_SECRET`, limitadas a los buckets respectivos;
`MEDIA_VALIDATOR_IMAGE=sha256:...`, `MEDIA_COORDINATOR_JOURNAL` privado y token.
Los dos puntos de entrada, local y R2, exigen un ID aprobado y vigente
antes de servir. La imagen histórica caducó y el nuevo release no está
autorizado para producción. La compactación sellada no ejecuta el decoder.
El journal SQLite tiene hasta 128 jobs y cancelaciones; backlog HTTP ocho, un
decoder simultáneo. Al llenarse rechaza nuevos jobs; no borra deuda automáticamente.
Es un límite acumulado, no únicamente concurrente: tras 128 jobs históricos
requiere mantenimiento sellado. No se acredita operación continua sin intervención.

## Reconciliación y retirada

DELETE de un original no demuestra que un PUT firmado tardío haya terminado.
En modo normal el servicio devuelve `reconcile` para cuarentena, conserva los
bytes privados y su cargo. El borrado público se confirma por lectura ausente
y cancela el job de forma durable antes de eliminar, evitando repromoción.
Las promociones públicas inciertas también conservan reserva y objeto hasta
reconciliación sellada. La incertidumbre se registra antes de PUT y sobrevive a
timeouts, reinicios y reintentos confirmados. DELETE/GET404 no cancela un PUT
anterior. Un placeholder público `/pending` tampoco se libera en modo normal.

Para liberar cuarentena, el operador debe detener la aplicación y la emisión de
subidas, revocar el firmante de PUT y verificar que todas las escrituras privadas
y públicas pendientes han drenado. Solo entonces iniciar mantenimiento con
`MEDIA_UPLOADS_SEALED=1` en backend/coordinador y credenciales de mantenimiento.
Esta variable **declara una precondición del operador**, no verifica R2 por sí sola.
El coordinador rechaza normalización y el backend deja de emitir subidas; se
confirma DELETE/GET ausente antes de liberar la reserva. No activar el flag sobre
infraestructura real sin esa preparación y autorización independiente.

Tras reconciliar el inventario durable y retirar todos los objetos registrados,
con aplicación/coordinador normal detenidos, ejecutar el coordinador con
`--compact-sealed`. Verifica ausencia de entradas y salidas antes de limpiar el
journal; no hay ruta HTTP de compactación. Las lecturas ambiguas conservan registros.
Rotar credenciales/token antes de reabrir. Se prueban estas precondiciones con
storage sintético; no se acredita drenaje ni borrado en una cuenta R2 real.

Rollback: detener las subidas/coordinador, conservar inventario y journal, volver
a la candidata anterior solo con subidas deshabilitadas. No activar originales
ni liberar cuota al retirar el decoder. La conciliación de datos previos sigue #48.

## Dependencias y publicación

El 26-12-2026 Kalista autorizó cambiar el wrapper dentro de la imagen
aislada a Elixir 1.20.5 / OTP 29.2.1, sobre Alpine 3.25.1 por digest.
`scripts/decoder` se compila por separado. Tanto el proceso principal como el
lector de salida arrancan la misma función fija con `-s Elixir.MediaDecoder main`.
OTP recibe los datos del trabajo después de `-extra`. El contenedor recibe un
tipo cerrado, un SHA-256 y una entrada de solo lectura. Los puertos de OTP
invocan FFprobe y FFmpeg con rutas y argumentos fijos. Se acota su salida
a 64 KiB y se comparte el plazo entre ambos. La resolución de nombres solo
consulta archivos locales. El coordinador Python conserva su propia
validación de bytes y metadatos. Se mantiene el commit FFmpeg
`e5a08f7c0e45e6d278a394ef19c97f0b8ad3ed45`, fuente verificada por checksum.
La compilación mínima desactiva autodetección, red, hardware y codecs ajenos al
contrato. Se conservan los formatos de entrada PNG/GIF/WebP y MP3/OGG/WAV/WebM.
GIF usa parser obligatorio; APNG y WebP animado se rechazan por estructura antes
de decodificar. WebM puede omitir duración declarada: siempre se comprueba el PCM
completo, nunca se trunca a diez segundos para conseguir aceptación.

La primera imagen con FFmpeg Alpine completo era GPL y tenía 210 matches. Se
retiró ese paquete. La compilación mínima declara LGPL 2.1 o posterior y conserva
su texto. FFmpeg explica cómo su configuración puede activar GPL en su
[documentación de licencia](https://ffmpeg.org/legal.html). Antes de distribuir
binarios hay que preparar fuentes correspondientes, avisos/licencias y revisar
las transitivas nativas del SBOM; no basta con atribuir LGPL a todo el conjunto.
Este trabajo local no autoriza ni acredita distribución legal/publicación.

El decoder construye la cabecera WAV canónica a partir de PCM16 completo.
Valida de forma independiente dimensiones, orden, CRC y descompresión acotada
del PNG o la estructura y longitud del WAV. Las ocho regresiones de CPython
quedan en una etapa de herramientas que genera el inventario de FFmpeg. La
imagen final recibe el JSON, los binarios, su licencia, el release OTP y su lanzador.
Se preservan el manifiesto y los checksums históricos en el repositorio.

CI verifica por separado el tar de octubre y los ocho hashes del runtime
histórico. Las copias de fuente en `docs/security/decoder-89432cb3/` se
guardan como texto para reproducir los hashes originales. La revisión de
octubre venció el 21-10-2026. El escaneo de la candidata no aplica VEX y
rechaza cualquier coincidencia, incluidas las ignoradas. El componente FFmpeg
se identifica por commit y hashes. No se presume cobertura completa de CVE
para una revisión git. Véase el [registro](workflows/f2-security/runs/2026-12-26-ci.md).

CI prepara pruebas reales del decoder/coordinador y SBOM CycloneDX 1.7 validado
con gate de vulnerabilidades de todas las severidades sobre la imagen exacta.
Tests del control BEAM usan replies sintéticos; tests HTTP del coordinador Python
usan decoder real y almacenamiento sintético. No son una prueba en R2, OBS ni un
ensayo de explotación del kernel. ARCH-06 y los restantes gates de F2 siguen abiertos.
