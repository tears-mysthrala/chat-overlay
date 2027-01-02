# Arquitectura F1/F2 y límites vigentes

El esquema describe la lectura en modo combinado. Kick permanece diferido (#54). En la instalación separada, el frente retransmite SSE desde el custodio.

```text
Configuración del operador -> Config (validación cerrada)
                                   |
Registro OTP <- Store por perfil <- Source por fuente/autorización
                   |                | Task cancelable + Mint TLS/WebSocket
                   |                | Twitch EventSub / YouTube API
                   |                + Kick API: estado de suscripciones
                   + <- firma RSA <- POST /hooks/kick
                   |
                  SSE <- Admission (100 lectores) <- Bandit / Plug
                   |
             lector y overlay: assets propios + textContent
```

El supervisor raíz usa `rest_for_one` para reconstruir dependencias de infraestructura; los supervisores de stores y fuentes usan `one_for_one`. Una fuente que cae no reinicia otra. Cada tarea está enlazada a su propietario y se cancela al perder demanda. Una fuente se comparte solo cuando plataforma, canal y contexto de credencial coinciden y su configuración es idéntica.

La primera vista activa la fuente; la última inicia una gracia de 60 segundos. El cierre TCP de un visor puede detectarse en la siguiente escritura/heartbeat (hasta 15 segundos adicionales). Admission libera explícitamente la reserva al finalizar SSE y monitoriza caídas. Los conectores no siguen leyendo indefinidamente sin lectores. Kick requiere suscripciones previamente aprovisionadas: sin demanda se verifican y descartan sus callbacks, sin conservar contenido.

Store tiene un único escritor, historial de 100 mensajes/30 minutos, replay de 512 eventos con caducidad y purga al borrar, deduplicación de 4096 claves y hasta 4096 barreras de borrado. Una inundación de borrados compacta todas las barreras del perfil, vacía el contenido y fuerza reset/degradado. Ninguna cola de mensajes por visor acumula el flujo: SSE consulta cambios cada 50 ms y escribe de forma síncrona. Un cursor caducado recibe snapshot; una escritura bloqueada tiene timeout de 5 segundos.

Límites de red: 4 aceptores con 128 conexiones máximas cada uno, 100 SSE globales, HTTP/2 desactivado, 30 cabeceras de 2048 bytes y línea de 2048 bytes, lectura HTTP 5 segundos. Los callbacks admiten 64 KiB y 250 solicitudes/s agregadas; TLS saliente usa destinos cerrados, DNS IPv4 público fijado a la conexión y verificación del hostname original. No se siguen redirecciones. Se rechaza IPv6 saliente para no introducir una segunda política incompleta.

El proxy termina HTTPS. El frente sirve los assets y traduce las solicitudes a operaciones cerradas del [protocolo mTLS](custodian-protocol.md). El custodio autoriza cada operación y mantiene los lectores, las credenciales y la conexión a PostgreSQL. El [corte del 08-10-2026](workflows/deployment/runs/2026-10-08-custodian-cutover-ui.md) comprobó la separación de redes y secretos en aquella instalación. El modo combinado no ofrece esa frontera. No hay ingestión general de chat.

El proxy de confianza puede aportar contexto de transporte y cuota anónima según [OAuth](oauth-runtime.md). La dirección reenviada no identifica al propietario.

Las respuestas de YouTube tienen un presupuesto de 2 MiB para páginas de 200 recursos y selección explícita de campos; el resto de respuestas/frames se limita a 256 KiB. El handshake WebSocket rechaza respuestas distintas de 101 y acota el contenido recibido. Las esperas upstream sobreviven a cerrar y reabrir visores.

## Identidad y lectura en F2

1. OAuth usa PKCE y liga el estado a una cookie de transacción. `OAuthFlow` consume el flujo una vez antes de contactar al proveedor. El escritor vuelve a comprobar la autorización al vincular la cuenta.
2. `Session` emite una cookie cifrada HttpOnly, SameSite=Lax y Secure según el transporte. Comprueba caducidad, época, revocación, perfil, proveedor e identidad vigente. La excepción local se limita a demo en loopback.
3. En las fuentes vinculadas, `Net` obtiene la credencial de `Tokens` y verifica la versión de la cuenta. El coordinador agrupa renovaciones y descarta trabajo obsoleto tras desvincular o volver a vincular. Las fuentes de operador conservan su propio camino. [#47](https://github.com/tears-mysthrala/chat-overlay/issues/47) trata de lectores F2.
4. El perfil guarda el hash de la capability OBS. Sin hash, la comprobación permite acceso al overlay. Al regenerar, se avisa a los overlays abiertos y se rechaza el enlace anterior. Al borrar el perfil se avisa también a los lectores. `Stream` registra la conexión y vuelve a comprobar el acceso. La sesión del lector se revalida durante SSE. Véanse los [límites de autorización](threat-model.md).

## Persistencia y multimedia

`Profiles` serializa los cambios y persiste antes de confirmarlos. [PostgreSQL](postgres-storage.md) aplica RLS por transacción. El modo explícito `json_demo` usa un documento compartido y carece de RLS. No hay conmutación automática a JSON. El historial de chat queda en RAM. La [recuperación offline](recovery.md) requiere conciliar permisos y objetos antes de restaurar.

El [inventario](media-storage.md) registra la reserva antes de aceptar la subida. El navegador envía los bytes al mismo origen en local o al bucket privado con un PUT firmado en R2. El coordinador somete el original a [cuarentena](media-quarantine.md), verifica la salida del decoder y la vincula al trabajo y al hash. El escritor comprueba de nuevo el permiso antes de activar la salida. `MediaCleanup` reintenta la retirada. Las URL externas siguen otra ruta y las resuelve el navegador.
