# ADR-0001: Motor independiente para akzSNIPER 2

**Estado:** Implementada. **Fecha:** 2026-11-25.
**Decisor:** usuario de akzSNIPER, mediante la peticion de construir version 2.

## Contexto

La version 1 acumulaba estado de escaneo, temporizadores, compra y recuperacion
junto con la interfaz y el laboratorio. Algunas hipotesis sobre los errores fueron
descartadas por sesiones posteriores. Se conservaran perfiles, preferencias,
limites, icono e historial y una vuelta comprobable a 1.8.0.

La API emite resultados y señales de cola compartidas sin identificador de compra.
No se puede demostrar la propiedad de todos los mensajes. La cotizacion no garantiza
que la oferta siga disponible al confirmar y el addon no controla la cola nativa.

## Decision

Un motor nuevo es propietario exclusivo de la sesion de produccion. Una politica
pura calcula cantidades y limites; un transporte propietario de una sola consulta
coordina lecturas; el motor controla los estados y las entradas de compra.
La interfaz existente se conecta mediante un adaptador y actualizaciones diferidas.
El motor de compra anterior se retira, no se conserva como alternativa activa.
Los laboratorios de lectura son mutuamente excluyentes con la sesion del motor 2.

Los estados son STOPPED, WAITING_SEARCH, SCANNING, ARMED, QUOTING, READY, CONFIRMING,
COOLDOWN, DRAINING y BLOCKED. Las transiciones comprueban que no exista solapamiento
entre busqueda propia y candidato/cotizacion. Las esperas de lectura tienen una
unica generacion y token; los resultados tardios se reconcilian por intento.

## Opciones consideradas

| Opcion | Riesgo de regresion visual/datos | Propiedad del motor | Coste |
| --- | --- | --- | --- |
| Seguir parcheando v1 | Bajo inicialmente | Dispersa | Creciente |
| Motor nuevo con adaptador de interfaz | Moderado y acotado | Unica | Moderado |
| Reescribir tambien ventanas y almacenamiento | Alto | Unica | Mayor |

Se escoge la segunda: permite cambiar la pieza problematica sin migrar formatos
que ya usan los perfiles, el controlador y los datos persistentes del usuario.

## Consecuencias

Se prueban por separado politica, transporte, estados e integracion visual. Se
conserva codigo de interfaz y laboratorios antiguos; no toda la interfaz se ha
reescrito. Los mensajes compartidos continuan siendo una limitacion: se registran
las incertidumbres en lugar de atribuir resultados por proximidad temporal.

Se conserva la opcion rapida de una unidad y la de lotes; no se garantiza que
cambiar de arquitectura gane ofertas que otro comprador haya adquirido antes.

## Validacion y seguimiento

- [x] Copia completa 1.8.0 y huellas verificadas.
- [x] Motor independiente y transporte de lectura sin llamadas de compra.
- [x] Interfaz y almacenamiento conservados, sin estado de ejecucion persistido.
- [x] Pruebas de generacion, duplicados, parada, presupuestos y resultados tardios.
- [x] Reproduccion de 87 intentos y comparacion contra 1.8.0 sin regresion de cola.
- [ ] Medicion de la proxima sesion real con version 2.

## Revisión 2.1.0: confirmación inmediata de la petición del jugador

La API generada de Forever restringe el inicio de la cotización; la función de
confirmación no tiene esa marca. La confirmación automática tras validar el
precio no exige otra entrada del jugador. El diseño inicial exigía dos entradas
por una suposición demasiado restrictiva, que se corrige en esta revisión.

Input sigue siendo la única fuente de una petición de compra. El evento nativo
puede confirmar solo ese intento, con su generación, cantidad y límites. Se
mantienen la opción manual, la confirmación única y el bloqueo de resultados
inciertos. Ningún temporizador abre ni confirma una compra. La UI observa el
resultado de la llamada y se actualiza después del despacho.

La reducción de espera de entrada se comprueba en Lua; la cola nativa requiere
medición real. No se presume eliminada por usar un callback.

La medicion real de las sesiones16 y17 confirma0ms hasta la llamada en17 intentos;
la mediana de precio a envio sigue en509/511ms. La hipotesis de eliminar esa cola
mediante el callback queda descartada para esta captura.

## Revision 2.2.0: ahorrar consultas de descubrimiento

Se evita el resumen previo en lotes de un solo objeto. Para2-6 se prioriza renovar
el resumen cuando no hay senal de oferta, con una comprobacion de profundidad
cada cuatro vueltas. No desaparece el respaldo contra resumenes incompletos.
El intervalo1s permite aprovechar disponibilidad nativa con piso propio0.5s entre
lecturas; un intervalo explicito mayor sigue vigente. Modo12 no cambia.

La simulacion compara800 fases a lo largo de una rotacion conjunta completa:
preparacion media1.212->1.116s con limites de red identicos. No equivale a medir
exitos reales. La cola posterior a precio sigue siendo un limite pendiente.

El evento nativo NEW_RESULTS solo se mide hasta validar su cache en este cliente.
GetAuctionInfoByID solo registra metadata una vez por objeto; no se convierte una
fila agregada de material en una orden PlaceBid sin cantidad y total comprobables.
