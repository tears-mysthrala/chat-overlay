# Chat Overlay

Overlay de lectura para Twitch y YouTube con panel de creador, vista OBS y alertas manuales. Usa Elixir/OTP, Bandit, Mint y frontend estático. Kick sigue diferido. F3 y F4 requieren autorización específica.

**F2 en curso** · La [matriz de evidencia](docs/verification.md) separa el cierre de [#21](https://github.com/tears-mysthrala/chat-overlay/issues/21) del corte de octubre y de la revisión documental sobre `2f26827`. El [backlog](docs/backlog.md) recoge las puertas pendientes. La instalación documentada separa frente y custodio mediante mTLS. Esta guía solo arranca la demo local.

## Probar con mensajes sintéticos

Para levantar la demo con Docker Compose, genera primero una clave de cifrado local (mínimo 32 caracteres) y arranca el contenedor:

```sh
export CHAT_ENCRYPTION_KEY="$(openssl rand -hex 32)"
docker compose -p chat-overlay-demo up --build
```

O creando un archivo local `.env`:

```sh
echo "CHAT_ENCRYPTION_KEY=$(openssl rand -hex 32)" > .env
docker compose -p chat-overlay-demo up --build
```

> **Conservación de la clave y persistencia:** La clave `CHAT_ENCRYPTION_KEY` cifra los tokens y estados OAuth en reposo (AES-256-GCM). Si se vinculan cuentas o se persisten perfiles (`config/local-profiles.json`), es imprescindible conservar la misma clave entre reinicios para poder descifrar los datos persistidos. En entornos de producción y en la release con custodia de secretos, el sistema falla de inmediato (*fail-closed*) si `CHAT_ENCRYPTION_KEY` no se define, está vacía, tiene menos de 32 bytes o coincide con la clave por defecto de desarrollo. Compose fallará con un mensaje explicativo si la variable no está definida.

Abre <http://127.0.0.1:4100/> para acceder al Panel de Creador o <http://127.0.0.1:4100/reader/demo> para la vista de lectura. Desde el panel puedes gestionar el enlace protegido de OBS Studio, probar las alertas de sonido con el reproductor integrado y simular la regeneración de tokens en caliente.

El perfil inicial de [demo](config/demo.json) carece de hash de capability. El overlay permite acceso sin token hasta que se configure. Tras regenerar el enlace, OBS necesita la nueva URL y el enlace anterior devuelve 401. Trata la URL completa como una credencial.

La demo copia la configuración inicial a un directorio privado en RAM. Las mutaciones autenticadas se pierden al recrear el contenedor. Docker puede presentar al servidor la IP del puente en vez de loopback: en ese caso el panel exige sesión y la demo sin OAuth se limita al lector. Para probar el panel sin credenciales, usa Mix en loopback. Para perfiles privados, consulta [PostgreSQL y RLS](docs/postgres-storage.md) y [operación](docs/operations.md).

Para detener la demo: `docker compose -p chat-overlay-demo down`.

Con Elixir 1.20.4 y OTP 29.1:

```sh
mix deps.get
mix check
CHAT_CONFIG=config/demo.json mix run --no-halt
```

PowerShell: `$env:CHAT_CONFIG='config/demo.json'; mix run --no-halt`. En ejecución local con Mix se permite la clave de desarrollo por defecto si `CHAT_ENCRYPTION_KEY` no se especifica. El puerto por defecto es 4100; `CHAT_PORT` permite otro puerto no privilegiado. El listener local se limita a loopback. El contenedor escucha internamente en todas sus interfaces, pero Compose publica únicamente en loopback.

## Configuración y Perfiles de Creador

Compose usa `CHAT_STORAGE=json_demo` y `CHAT_CONFIG`. El custodio con `CHAT_STORAGE=postgres` rechaza `CHAT_CONFIG`. JSON no proporciona RLS.
- Conectores de chat: Twitch (Helix + EventSub WebSocket) y YouTube (Data API v3 con autodescubrimiento y soporte multistream).
- Capability Tokens: Hash SHA-256 en reposo y verificación en tiempo constante. Los enlaces de OBS se regeneran de forma atómica en caliente vía API o panel sin reiniciar el servidor.
- [Multimedia](docs/media-storage.md) con almacenamiento local privado o R2 y [cuarentena](docs/media-quarantine.md). Las URL externas se comprueban al guardarlas. El navegador vuelve a resolver el destino y el servidor no inspecciona esos bytes.

Los [lectores](docs/platforms.md) admiten credenciales del operador por referencia al entorno o cuentas OAuth vinculadas con renovación coordinada. No incluyas enlaces privados, firmas, tokens ni sus prefijos en logs, commits o capturas.

## Validación y Auditoría de Seguridad

```sh
mix check
python3 scripts/security_static.py
python3 scripts/check_traceability.py
python3 scripts/scan_secrets.py
docker build --target validation -t chat-overlay:validation .
docker run --rm --network none --cpus 2 --memory 1g -e ERL_FLAGS='+S 2:2' chat-overlay:validation mix run --no-start scripts/load.exs 30
```

Documentación detallada en:
- [Arquitectura](docs/architecture.md)
- [Contrato de Eventos](docs/event-contract.md)
- [Modelo de Amenazas](docs/threat-model.md)
- [Operación](docs/operations.md)
- [Dependencias](docs/dependencies.md)
- [Cumplimiento](docs/compliance.md)
- [Verificación y Evidencias](docs/verification.md)
- [Handoff](docs/agent-handoff.md)

El historial de chat vive exclusivamente en memoria (RAM), con un límite estricto de 100 mensajes y 30 minutos por perfil. Un reinicio purga el historial. La recuperación SSE ofrece replay acotado o reset/snapshot consistente.
