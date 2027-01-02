# Backlog F2 al 02-01-2027

Revisión de `2f26827` para [#41](https://github.com/tears-mysthrala/chat-overlay/issues/41). El [inventario del 08-10-2026](workflows/deployment/runs/2026-10-08-debt-closeout.md) partía de `640ef84` (PR #68). El [índice #55](https://github.com/tears-mysthrala/chat-overlay/issues/55) sigue abierto. La [matriz](verification.md) separa las pruebas ejecutadas de las puertas pendientes.

## Cierre del producto existente: F2

- #32: cuotas y limpieza duradera implementadas (PR #57). Revisar aceptación contra almacenamiento local actual y distinguir cobertura R2.
- #48: eliminación/revocación y saneamiento: conciliar pruebas de limpieza, fallos/reinicio y aislamiento A/B; no borrar datos reales para acreditar el gate.
- #51: persistencia PostgreSQL/RLS y aceptación conciliadas en [registro 09-10](workflows/deployment/runs/2026-10-09-persistence-acceptance.md): roles/pool/A-B/fallos/concurrencia/reinicio/export probados. Cerrado por PR #78 (main65a22e5).
- #40: herramientas y procedimiento de recuperación/rotación conciliados en [registro 09-10](workflows/deployment/runs/2026-10-09-recovery-acceptance.md), 6+7 pruebas PASS. ENOSPC, EIO y SIGKILL durante staging probados en [fallos reales](workflows/deployment/runs/2026-10-09-recovery-faults.md) en PR #80. #40 cerrado. La periodicidad/custodia redundante y descarga remota independiente siguen en operación #38.
- #49 sigue abierto tras integrar la cuarentena y el coordinador (PR #65). Conciliar pruebas negativas, límites y artefacto desplegado. Revisar también el runtime del coordinador en [#87](https://github.com/tears-mysthrala/chat-overlay/issues/87).
- #62: almacenamiento local privado implementado y aceptación conciliada en PR #77:24 regresiones de aplicación y12 de disco/coordinador PASS, despliegue/panel/OBS referenciados. Cerrado mediante PR #77 (main32e18b2). R2/S3 no es requisito de la instalación local; cuarentena global sigue en #49.
- #64 cerrado por PR #76. La [aceptación de la vista previa manual](workflows/deployment/runs/2026-10-09-preview-acceptance.md) no cubre eventos automáticos de follows o suscripciones.
- #47: lectores usan coordinador OAuth; queda cerrar matriz de expiración, refresh, revocación y recuperación, no desarrollar otra integración equivalente.
- #43: UI y pruebas de navegador integradas (PR #68); Twitch real, OBS, audio y revocación probados. Callback nuevo Google/YouTube posterior al corte pendiente.
- #39: separación frontend/custodio desplegada y verificada. Completar matriz operativa y seguir incompatibilidad CSP en #69.
- #42: reconciliar ASVS y regresiones con implementación/evidencia actuales; no declarar conformidad completa.
- #41: actualizar contrato, arquitectura, verificación y handoff; separar registros históricos de estado vigente.

## Validación y distribución

- [#34](https://github.com/tears-mysthrala/chat-overlay/issues/34) registra [4 h sintéticas aceptadas](workflows/deployment/runs/2026-10-09-soak.md). El intento de 24 h terminó con código 255 y sin informe. El reintento del 09-10-2026 no tiene aceptación documentada. No sumar duraciones.
- #44: fallos/cuotas/latencia y recuperación de conectores en candidata; separar fixtures y upstream real.
- #35: firma, procedencia y evidencia ligada al mismo artefacto.
- #36: licencias de runtime, imagen y assets antes de distribución.
- #45: condiciones vigentes de plataformas, atribución y visualización.
- #37: evaluación de aplicabilidad/privacidad y revisión humana; no es dictamen automático.
- #38: soporte, actualización e incidentes; incluir renovación de certificados mTLS, backup y restauración.
- #46 mantiene el seguimiento de CI. Las [protecciones verificadas el 09-10-2026](workflows/deployment/runs/2026-10-09-ci.md) no acreditan el estado actual.
- #50 sigue abierto. Venció la fecha de revisión de OpenVEX del 21-10-2026.
- #69 requiere resolver la inyección del borde sin debilitar CSP.
- #70 cerrado por PR #74. La [corrección de build](workflows/deployment/runs/2026-10-09-postgrex-build.md) verifica la fuente de Postgrex antes de ajustar sus metadatos.
- #4: cierre global de aceptación; permanece abierto hasta acreditar sus condiciones.

## Desarrollo y propuestas posteriores

- #63: escalado automático de originales grandes dentro del decodificador aislado; aún no implementado. Las copias reducidas offline no acreditan esta función.
- #52: definir bot/comandos/acciones y, si se decide incluirlos, eventos automáticos de alertas; alcance y permisos concretos antes de implementar.
- #53: personalización avanzada; runners únicamente si el caso de uso los necesita.
- #54: Kick continúa diferido; no se reactiva por actualizar este inventario.

## Orden de ejecución

1. Consolidar evidencia y corregir documentación obsoleta (#41/#55), cerrando tickets solo al comprobar toda su aceptación.
2. Comprobar si existe informe del reintento de #34 antes de programar otra ejecución. Revisar #42/#44 y preparar #35–#38/#45/#46.
3. Resolver #69 y revisar #50 y #87. Repetir las pruebas afectadas por cambios de código o imagen.
4. Completar #63. Definir después #52; #53 depende de una necesidad concreta.

No hay nuevas funciones, cambios de producción ni cierres de issues implícitos en este documento.
