# Procedimiento local

1. Verificar contrato, issue real, rama y worktree; preservar modificaciones ajenas.
2. Leer el registro anterior y los resultados terminales de tareas delegadas.
   Un fallo por cuota no cuenta como revisión ni como validación.
3. Trabajar en una unidad y probar regresiones relevantes. Fijar una imagen de
   validación antes de la suite completa; no editar archivos montados durante ella.
4. Ejecutar `sh scripts/ci_tests.sh` sin red y comprobar ambos reportes con
   `python3 scripts/check_test_report.py output/tests/exunit-0.json output/tests/exunit-424242.json`.
   Conservar errores y resultados con su revisión.
5. Ejecutar revisión estructurada antes de commit/entrega; resolver hallazgos
   aceptados y repetir únicamente los checks afectados.
6. Para ADR0005 A/B, verificar DB/decoder reales locales y luego la integración.
   Conservar límites pendientes; no convertir fixtures en acreditación de producción.
7. No hacer merge, publicar ni desplegar sin la autorización correspondiente.
   Hallazgos sensibles siguen DEV-09, fuera del informe público.
8. Seguir el [procedimiento de cuarentena](../media-quarantine/procedure.md)
   para fijar y probar los dos ID. En el mismo entorno Python de auditoría,
   ejecutar `python3 scripts/audit_image.py "$CANDIDATE_ID" --decoder` para la
   candidata y `python3 scripts/audit_image.py "$ARCHIVE_ID" --decoder-archive`
   para la imagen retirada. Verificar los dos informes completos por separado.
   Ejecutar `python3 scripts/test_decoder_vex.py` y
   `python3 -O scripts/test_decoder_vex.py`. No aplicar dispensas de octubre ni activar
   una candidata por su resultado de CI. Comprobar la negativa de arranque
   de ambos coordinadores con una imagen caducada o sin aprobar.
