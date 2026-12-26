# Validación local de cuarentena — Refs #49

Solo entorno sintético; no cuentas, publicación, merge ni despliegue.
Comprobar contrato/ADR0005, rama/worktree y cambios antes de continuar.

1. `docker build -f Dockerfile.media-validator -t chat-overlay:media-validator .`.
   Verificar el release OTP, sus pruebas, FFmpeg y las ocho regresiones CPython de la etapa de herramientas.
2. Desde la raíz, usar Bash en Linux y un daemon Docker aislado. Probar primero
   la candidata por ID con almacenamiento sintético. Descargar el tar retirado
   y comprobar su SHA-256 antes de cargarlo, como en el trabajo
   [`media-decoder` de CI](../../../.github/workflows/ci.yml). Para la segunda
   ejecución, sustituir el ID de la candidata por el del archivo solo en los
   procesos de prueba. Detenerse ante cualquier error.

   ```bash
   set -eu
   probar_decoder() {
     MEDIA_VALIDATOR_IMAGE="$1" python3 scripts/test_media_sandbox.py -q
     MEDIA_VALIDATOR_IMAGE="$1" python3 scripts/test_media_coordinator.py -q
   }
   CANDIDATE_ID=$(docker image inspect --format '{{.Id}}' chat-overlay:media-validator)
   ARCHIVE_ID=sha256:89432cb33a13415bb42558259ccf1ea299118d0163547555f8644ae11b0f8bff
   test -n "$CANDIDATE_ID"
   test "$ARCHIVE_ID" != "$CANDIDATE_ID"
   probar_decoder "$CANDIDATE_ID"

   (
     tar_retirado=$(mktemp)
     trap 'rm -f -- "$tar_retirado"' EXIT
     curl --fail --location --proto '=https' --tlsv1.2 --output "$tar_retirado" \
       https://github.com/tears-mysthrala/chat-overlay/releases/download/decoder-89432cb3-20261007/decoder-89432cb3.tar
     printf '%s  %s\n' '1dc0c8e7da9a6fb11b449a22f1a36da9f44aad824b25a3075f8b044b68a00ae5' "$tar_retirado" | sha256sum --check --strict
     docker load --input "$tar_retirado"
   )
   test "$(docker image inspect --format '{{.Id}}' "$ARCHIVE_ID")" = "$ARCHIVE_ID"
   probar_decoder "$ARCHIVE_ID"
   ```

3. En la misma sesión, activar el entorno de auditoría de CI con
   `jsonschema==4.26.0` y `referencing==0.37.0`. Ejecutar
   `python3 scripts/audit_image.py "$ARCHIVE_ID" --decoder-archive` para registrar
   los hallazgos históricos y `python3 scripts/audit_image.py "$CANDIDATE_ID" --decoder`
   para exigir cero coincidencias sin VEX. Revisar los SBOM con FFmpeg propio
   y, en la candidata, OTP. No inferir cobertura CVE de release para un commit git.
4. En la imagen BEAM de validación, ejecutar `sh scripts/ci_tests.sh` sin red.
   Con los dos informes disponibles en el host, ejecutar
   `python3 scripts/check_test_report.py output/tests/exunit-0.json output/tests/exunit-424242.json`
   y completar los controles estáticos, JS y Gitleaks.
5. Revisión scoped independiente, fixes/regresiones y commit local `Refs #49`.
6. Candidata separada con OAuth/PostgreSQL: comprobar autorización, persistencia
   y ledger sobre su misma revisión antes de pedir aprobación de entrega.

No declarar F2 cerrado sin revisión humana, CI remota, R2/OBS y gates operativos.
Sellado exige detener emisión, revocar firmante y drenar escrituras antes del flag.
Rollback conserva ledger/journal y deshabilita subidas.
