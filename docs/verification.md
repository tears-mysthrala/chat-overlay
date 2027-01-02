# Verificación F2 — evidencia por candidata

**Corte documental del 02-01-2027 sobre `2f26827`.** F2 está autorizada y sigue en revisión. Los resultados corresponden a las revisiones indicadas. Ninguna fila acredita por sí sola el estado del servicio hoy, una certificación o permiso de publicación. Véanse el [backlog](backlog.md) y el [handoff](agent-handoff.md).

## Candidatas del 02-10-2026

| Candidata | Comando / prueba | Resultado observado | Límite |
| --- | --- | --- | --- |
| #56, `86e0d0a` | `mix check`, pre-push, CI run 36986799200 | 211 pruebas; gates remotos verdes | Atomicidad JSON; no equivalencia RLS |
| #57, `f85882b` | `mix check`, `node --check priv/static/app.js`, pre-push | 234 pruebas, build/smoke/auditoría local pasan | R2 simulado; CI verificar en PR; sin OBS actualizado |
| #40, `3ba84d3` | `mix check`, `test/recovery_test.exs` | 240 pruebas; copia/rotación/restauración sintéticas | No instancia real ni corte eléctrico |
| [PR #33](https://github.com/tears-mysthrala/chat-overlay/pull/33), `aae4519` | Instrumentación de carga y memoria | Integrada el 05-10-2026 | Preparó la medición. El ensayo de 4 h se registró el 09-10-2026 |

El número de pruebas identifica una ejecución y revisión concretas, no un umbral
fijo de calidad. Consultar GitHub para el estado remoto de cada PR antes de merge.
No se atribuye una revisión CodeRabbit completa a un resultado limitado por cuota.

## Requisitos y pruebas presentes en la base

La existencia de una prueba indica qué puede reproducirse. Los resultados fechados enlazan a la ejecución correspondiente.

| Contrato | Prueba o registro | Cobertura y límite |
| --- | --- | --- |
| ARCH-06, SEC-07/10 | [Roles](../test/custodian_role_test.exs), [mTLS](../test/custodian_tls_test.exs), [corte del 08-10](workflows/deployment/runs/2026-10-08-custodian-cutover-ui.md) | Se comprobaron procesos, redes y secretos del entorno. Quedan proxy y SSE extremo a extremo [#39](https://github.com/tears-mysthrala/chat-overlay/issues/39), CSP [#69](https://github.com/tears-mysthrala/chat-overlay/issues/69) y redacción de logs por capa |
| SEC-12/14 (#23, #30) | [Sesiones](../test/web_session_auth_test.exs), [flujo OAuth](../test/oauth_flow_test.exs) | Acceso A/B, logout y consumo único. Revisar alta inicial y reautenticación de cambios sensibles en #42/#48 |
| ARCH-03, SEC-15 (#25) | [Credenciales de lectura](../test/reader_credentials_test.exs), [carreras de renovación](../test/token_lifecycle_gate_test.exs) | Desvinculación, versiones y aislamiento. Falta la matriz con proveedor real de #44/#47 |
| SEC-09 (#28) | [Overlay y SSE](../test/web_f2_test.exs), [registro posterior al corte](workflows/deployment/runs/2026-10-08-debt-closeout.md) | Regeneración y borrado con SSE abierto en tests. El 401/200 observado en enlaces no mide el tiempo de cierre de cada socket ni acredita todo el alcance de solo lectura |
| SEC-13 · Persistir antes de confirmar | `profile_persistence_test.exs`, `profile_storage_test.exs` | Revisión #56 y [aceptación #51](workflows/deployment/runs/2026-10-09-persistence-acceptance.md): fallos y reinicio probados, sin fallback JSON |
| SEC-05/17 · Cuota y limpieza | [Reservas](../test/media_ledger_test.exs), [aceptación local del 09-10](workflows/deployment/runs/2026-10-09-local-media-acceptance.md) | PR #57 añadió inventario persistente. #62 acredita 24 pruebas de aplicación y 12 de disco/coordinador. Sin R2 real. Quedan conciliación de cuota #32 y baja integral #48 |
| SEC-15 · Recuperación y clave | `recovery_test.exs`, [runbook](recovery.md) | [Aceptación #40](workflows/deployment/runs/2026-10-09-recovery-acceptance.md) y [EIO/SIGKILL/ENOSPC](workflows/deployment/runs/2026-10-09-recovery-faults.md) probados; aprobación antes de operación real y operación continua #38 pendiente |
| Aislamiento de almacenamiento SEC-13 | [PostgreSQL local](postgres-storage.md), `test_postgres/rls_test.exs`, boot/restart del producto | ADR0005 implementada; rol/pool y mutaciones reales, 26 PASS por semilla (0 y 424242), boot/restart PASS; separación desplegada en PR #67. [Aceptación #51](workflows/deployment/runs/2026-10-09-persistence-acceptance.md). No protege de aplicación totalmente comprometida ni cierra #39/distribución; JSON **no acredita** RLS |
| SEC-17 · Formato real | [Pipeline](../test/media_pipeline_test.exs), [cuarentena](media-quarantine.md) y ensayo local #62 | Normalización, hash y permiso al finalizar. Faltan aceptación global #49 y revisión del coordinador #87 |
| SEC-01/02 · Seguridad | [Modelo de amenazas](threat-model.md) y [selección ASVS](asvs-f2.md) | Cobertura parcial y riesgo residual en [#42](https://github.com/tears-mysthrala/chat-overlay/issues/42) |
| DEV-13 · Navegador y OBS | [Cierre de deuda del 08-10](workflows/deployment/runs/2026-10-08-debt-closeout.md), [vista previa del 09-10](workflows/deployment/runs/2026-10-09-preview-acceptance.md) | Twitch, mensaje en OBS, imagen y audio manuales documentados. Seis pruebas de preview con semilla 0. Quedan callback Google posterior al corte y matriz web #43/#44 |
| Publicación | [índice #55](https://github.com/tears-mysthrala/chat-overlay/issues/55) | #4 y gates técnicos/humanos; sin autorización de merge/despliegue |

## Evidencia histórica — cierre #21 (30-09-2026)

Lo siguiente conserva los resultados declarados para aquella entrega; no se ha
repetido en esta revisión ni se extiende a código posterior. Las afirmaciones de
multimedia se limitan a extensión/MIME declarados: no prueban formato real.

## 1. Evidencias de entrega de Fase F2 (issue #21)

| Área / contrato | Evidencia reproducible | Resultado local |
| --- | --- | --- |
| DEV-01/04/16 | `scripts/check_traceability.py`, issues #17, #19, #21 | PASS; ramas `feat/17-*`, `test/19-*`, `docs/21-*` y trazabilidad remota verificadas |
| ARCH-01/SEC-03 | `mix check`: formato, compilación y ExUnit | 110 pruebas PASS (incluye crypto, media, profiles, web, stream, connectors, load); 0 advertencias de compilación (`--warnings-as-errors`) |
| SEC-09 | `test/crypto_test.exs`, `ChatOverlay.Crypto` | Capability Tokens opacos de 32 bytes URL-safe (`generate_capability_token/0`), hashing SHA-256 en reposo (`hash_token/1`), verificación en tiempo constante (`Plug.Crypto.secure_compare/2`) para mitigar ataques de temporización |
| SEC-15 | `test/crypto_test.exs`, `ChatOverlay.Crypto` | Cifrado simétrico autenticado AEAD (AES-256-GCM) nativo OTP (`:crypto.crypto_one_time_aead/6`) para credenciales en reposo, payload versionado (`v1:...`) y IV aleatorio por registro; OAuth 2.0 PKCE (`code_verifier` + `code_challenge` S256) y firmado criptográfico de `state` HMAC-SHA256 con timestamp y expiración anti-CSRF |
| SEC-05 | `test/media_test.exs`, `ChatOverlay.Media` | Firma SigV4, límites declarados y rechazo de extensión SVG. La referencia de #21 a 10 MB no demostraba contabilidad acumulada, limpieza, formato real ni coste del servicio |
| SEC-06 | `test/media_test.exs`, `ChatOverlay.Net` | Validación y desinfección de URLs externas con comprobación de esquema HTTPS, extensiones permitidas y resolución DNS de IP pública contra SSRF (`ChatOverlay.Net.public_ip?/1`), bloqueando loopback, redes privadas e IPv6 |
| DEV-13 / SEC-07 | OBS Studio 32.2.2 en vivo (`scripts/test_obs_f2.py`) | PASS en vivo en OBS Studio 32.2.2 real (CEF 152.0.7977.83 / Wayland) mediante OBS WebSocket v5: 5 estados verificados con capturas visuales en `artifacts/` (401 sin token, 200 con token streaming SSE, 401 al recargar tras revocación, restauración con nuevo token, fondo transparente RGBA=0). CSP endurecida con hash SHA-256 del CSS inyectado por OBS (`'sha256-Yd1GhiWi47kUsi/SDfKQTY7E39TboDOQOjTJBsT0GQg='`), 0 advertencias en consola CEF y sin `unsafe-inline` |
| PROD-01/SEC-09 | Panel de Creador (`/`, `priv/static/`) | Interfaz de panel con sección de enlace OBS, botón de copia rápida, advertencia de revocación, pestañas de alertas multimedia (URL externa vs Cloudflare R2), reproductor de audio de prueba HTML5 y vista previa de miniaturas de imagen |
| SEC-08 | `scripts/smoke_image.py` | Arranque real no root (UID 65532), raíz de solo lectura, capacidades eliminadas, límites efectivos de CPU/RAM/PID, CSP, readiness y SSE |
| SEC-10 | `scripts/scan_secrets.py` (Gitleaks) | Se declararon cero hallazgos en fuentes. Mostrar un prefijo de token no acredita anonimización. No se verificaron con este escaneo los logs de aplicación, proxy ni OBS |
| SUP-02/06 | Hex 2.5.1 y `scripts/inventory.exs` | 0 avisos de seguridad Hex tras actualizar dependencias; inventario con licencias |
| SUP-04 | `scripts/audit_image.py` | CycloneDX 1.7 válido, aplicación + runtime + imagen; componentes inspeccionados |
| SUP-07 | `scripts/audit_image.py` con VEX aprobado | PASS: 0 activos, 4 ignorados en ignoredMatches mediante `vex.openvex.json` (aprobado por Kalista; zlib/busybox sin parche upstream) |

## 2. Histórico de Verificación F1 (issue #15)

| Área / contrato | Evidencia reproducible | Resultado local |
| --- | --- | --- |
| DEV-01/04/16 | `scripts/check_traceability.py`, issue #15, rama/worktree propio | PASS; issue real y trazabilidad remota verificados |
| ARCH-01/SEC-03 | `mix check`: formato, compilación y ExUnit | 78 pruebas PASS (incluye resolución dinámica, unificación multistream, mitigación de CSRF/Origin y fallbacks); 0 advertencias de compilación (`--warnings-as-errors`) |
| REL-01/02/03 | event/adapters/store/stream tests | Esquema de eventos, Unicode, dedup, borrados, caducidad, filtrado, replay SSE y continuidad de Store sin pérdida de historial |
| REL-04/06 | store/socket/http tests | Límites de historial (100 msgs / 30 min), buffers de replay, tombstones, JSON, frames y límite de cuerpo HTTP (256 KiB) |
| Recuperación | HTTP/source/profiles tests | Caída aislada, reconexión limpia, tareas sin huérfanos, gracia de 60 s sin visores y desvinculación atómica de fuentes offline |
| Protocolos | connectors/resolver/socket tests | YouTube Data API v3 (OAuth y API Key), Twitch EventSub WebSocket + Helix + GraphQL con variables parametrizadas (ARCH-07); Kick diferido |
| SEC-05/07 | Chromium local y OBS Studio | Texto HTML literal sin nodos ejecutables (DOM text nodes), assets locales, fondo transparente, responsive, CSP restrictiva |
| SEC-06 | event tests + Net | Destinos cerrados con validación de IP pública, bloqueo de loopback/red privada/IPv6. Estos tests no acreditan el TLS de producción |
| REL-08 | `scripts/load.exs 60` (29-09-2026); [registro de carga #34](workflows/deployment/runs/2026-10-09-soak.md) (09-10-2026) | Prueba histórica: 4.500 eventos, 45.000/45.000 entregas, 0 errores, p95 49 ms, RAM BEAM 468 MB → 365 MB. Cuatro horas aceptadas: 7.215.000/7.215.000 entregas, 0 errores, p95 50 ms (objetivo <100 ms), sin OOM y recursos estables en la ventana analizada. Prueba de 24 horas iniciada; resultado y análisis pendientes. |
| DEV-13 | OBS Studio 32.2.2 en vivo (`obs-browser` CEF 152.0.7977.83) | PASS verificado mediante `scripts/test_obs_validation.py`: canal alfa transparente (RGBA=0), tipografía nítida, badges de Twitch/YouTube unificados, reconexión limpia tras ocultar/mostrar fuente y snapshot sin mensajes duplicados |
| DEV-13 | Plataformas reales en vivo | Twitch (chat y metadatos reales de `gilraennr` y `revenant`); YouTube (canal y directo activo de `gilraennr`); Kick diferido |
| COMP-01/10 | Matriz de cumplimiento y plataformas | Actualizado en `docs/compliance.md` y `docs/platforms.md` con justificación formal de diferimiento de Kick |

## 3. Método y límites

ExUnit utiliza fixtures sintéticas, transporte HTTP local, mock de WebSocket y servidores locales de prueba aislados; no contacta APIs externas por defecto. Entorno de validación: Elixir 1.20.4/OTP 29.1 sobre Linux amd64 y contenedor Alpine 3.24.2 endurecido.

- **Carga sintética (REL-08)**: 10 perfiles, 30 fuentes demo, 100 lectores SSE concurrentes, ráfagas de 200 eventos/s durante 10 s y 50 eventos/s durante 50 s adicionales. Se verificó latencia p95 de 49 ms (muy inferior al umbral de 100 ms) y descenso controlado de memoria tras recolección de basura de la VM de Erlang. La prueba de carga de 24 horas permanece pendiente antes de una distribución pública general.
- **Validación en OBS Studio 32.2.2 (DEV-13 / SEC-07)**: ejecutada contra OBS Studio 32.2.2 real en Linux (Wayland) mediante OBS WebSocket v5 (`ws://127.0.0.1:4455`). En F1 (`scripts/test_obs_validation.py`) se verificó la transparencia y reconexión de fuentes. En F2 (`scripts/test_obs_f2.py`) se verificó el ciclo completo de seguridad: rechazo 401 de accesos sin token, admisión 200 con streaming SSE con capability token, rechazo al recargar el enlace revocado y restauración inmediata de servicio, con estricto cumplimiento de CSP mediante hash SHA-256 para el CSS de OBS.
- **Multimedia (SEC-05/17)**. La prueba de firma se limitó a la petición de subida. La contabilidad duradera posterior se describe en [inventario](media-storage.md).
- **Kick** quedó diferido por decisión del operador en #15. La evidencia de Twitch, YouTube y OBS se limita a las versiones y flujos probados.

## Mapeo ASVS actual (#42)

La [selección ASVS 5.0.0](asvs-f2.md) contrasta IDs y niveles con una revisión fija
del repositorio oficial. Mantiene estados parciales, no validados y pendientes;
no constituye evaluación L2 completa ni autorización de publicación.

### Preparación de evidencia de carga sostenida — issue #4

La herramienta `scripts/load.exs` registra memoria total de BEAM y procesos cada
minuto, duración real e instantes UTC, y admite una etiqueta de revisión del código.
Histograma acotado y percentiles conservadores comprobados por
`test/load_metrics_test.exs`. Metodología y comandos reproducibles en
[scripts/README.md](../scripts/README.md#carga-sostenida-sintética-issue-4-rel-08).
Esta instrumentación no acredita estabilidad por sí sola. La ejecución de cuatro
horas y su análisis de recursos están completados y aceptados en el registro
inferior. La ejecución de 24 horas, su análisis y la aprobación humana de
publicación siguen pendientes bajo #4/#34.

### Carga de cuatro horas — 09-10-2026 (#34)

Sobre `640ef84` se aceptaron 7.215.000/7.215.000 entregas, cero errores y p95 local de 50 ms, sin OOM. El [registro de carga](workflows/deployment/runs/2026-10-09-soak.md) contiene el análisis de memoria y procesos. Según [#34](https://github.com/tears-mysthrala/chat-overlay/issues/34), el primer intento de 24 h terminó con código 255 sin informe. Se inició otro el 09-10-2026. Falta acreditar su resultado.
