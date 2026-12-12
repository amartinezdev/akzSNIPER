# akz**SNIPER**

Sniper para la casa de subastas de **WoW Forever** (subastas de materias primas,
`## Interface: 16001`). Vigila los objetos que eliges y compra en cuanto aparece
una oferta **por debajo de tu precio máximo**, con una sola pulsación por compra.
Lleva un libro con lo que compras y vendes: cuánto ganas, qué día y con qué objeto.

## Instalación

1. Copia la carpeta `akzSNIPER` en `World of Warcraft\_forever_\Interface\AddOns\`.
2. Entra en el juego (o `/reload`) y abre la casa de subastas.
3. Abre la ventana con `/akz` o con el icono del minimapa.

## Uso

- **Editar**: marca los objetos que quieres vigilar y escribe su **precio máximo**
  por unidad (`2s55c`, `3s`, `80c`). Cada objeto tiene un único precio, el mismo en
  todos los perfiles. «Añadir objeto» por ItemID y categorías (Minería, Plantas,
  Telas, Cuero, Encantamiento, Otros).
- **Modos 1-6**: vigila exactamente esos objetos; con ofertas dentro de precio,
  esas primero; sin ofertas, revisa cada objeto por turnos.
- **Todos**: vigila todos los objetos activos; **tu lista de prioridades va
  primero, en su orden** (hasta 6, «Añadir prioridad» en Editar) y luego el resto.
- **F11**: iniciar / parar.
- **Tecla de compra** (por defecto `SPACE`, se cambia en Opciones): cada pulsación
  consulta el precio y compra si sigue dentro de tu máximo. El juego exige una
  pulsación por compra: el addon nunca compra solo.
- **Perfiles**: guarda y carga plantillas de objetos, modo e intervalo. Un clic en
  un perfil de la ventana lo carga (con el sniper parado).
- **Opciones**
  - *Compra*: unidades y gasto máximos, reserva de oro, tecla, vía rápida, lotes
    crecientes (x1, x4, x8…), gasto máximo por objeto y sesión.
  - *Precios y bajadas*: comprar bajadas bruscas, margen del máximo sugerido.
  - *Sonido, icono, idioma*: sonido al iniciar y al comprar, volumen, icono del
    minimapa e idioma.

## Idioma

Español e inglés. Por defecto sigue el idioma del cliente del juego (español en
clientes `esES`/`esMX`, inglés en el resto). En Opciones > Sonido, icono, idioma
puedes forzar Español o English; se aplica al hacer `/reload`.

## Seguridad

- **Nunca** se paga una unidad por encima de tu precio máximo.
- Cada compra empieza con una pulsación tuya; los temporizadores no compran.
- Se respeta la reserva de oro y los límites de unidades y gasto.

## Historial y ganancia

- **Solo cuenta el personaje que compra** con akzSNIPER (se fija con la primera
  compra). Lo que vendan o publiquen tus otros personajes no entra.
- Cada carta de venta de ese personaje gasta sus **compras más antiguas primero**
  (FIFO) hasta que no queden; lo que sobra no cuenta.
- **Beneficio de un día** = lo que han dado las compras de ese día al venderse (sin el
  5 % de la casa de subastas) − lo que costaron − depósitos perdidos − lo enviado por
  correo a otros personajes (sale sin beneficio). Lo no vendido no suma hasta venderse.
- **Por vender**: lo comprado aún sin vender, dónde está y si **cuadra** con lo que el
  personaje tiene de verdad (bolsas, banco, correo y subasta). Nunca ajusta nada solo.
- **Cuadre de oro** de la última sesión: oro final − inicial frente a cartas − compras
  − depósitos.
- **GANANCIA ESTIMADA** (ventana principal): lo comprado en la sesión, cada unidad a lo
  que da o dará: vendida a su precio de venta, en subasta a tu precio publicado, sin
  publicar al precio de mercado (percentil 75 de los precios vistos en 3 h), × 0,95,
  − lo pagado.

## Datos

Todo se guarda en `WTF\Account\<cuenta>\SavedVariables\akzSNIPER.lua` (tabla
`akzSNIPERDB`): el juego lo escribe al hacer `/reload` o salir. El detalle se guarda
7 días; los resúmenes por día 120 días y por mes siempre.

## Tests (desarrollo)

`tests\` simula el cliente (`mock_wow.lua`) y comprueba el motor, la ventana y el
libro. Necesitan Python 3 y `lupa` (Lua 5.1):

```
pip install lupa
python tests\verify_v2.py       # todo
python tests\verify_book24.py   # libro y ganancia
```

## Traducir

Todos los textos están escritos en español en el código, marcados con
`AKZ_L"texto"`; la traducción inglesa está en la tabla `AKZ_LANG_EN` al final de
`akzSNIPER_UI.lua` (clave = el texto en español). Lo que no tenga traducción se ve en
español. `tests\verify_book24.py` comprueba que no falte ninguna.

## Estructura

| Archivo | Papel |
|---|---|
| `akzSNIPER_UI.lua` | Idioma, ventanas, estilo, formato de dinero |
| `akzSNIPER_Scanner.lua` | Categorías, lista por defecto, modos, prioridades, perfiles |
| `akzSNIPER_History.lua` | Líneas del Historial y diagnóstico interno de compras |
| `akzSNIPER_Policy.lua` | Reglas puras de compra (cantidades y límites) |
| `akzSNIPER_Transport.lua` | Una consulta a la subasta cada vez |
| `akzSNIPER_Engine.lua` | Motor de compra (estados, cotización y confirmación) |
| `akzSNIPER.lua` | Ventana principal, opciones, precios, libro, correo y stock |
| `akzSNIPER_Minimap.lua` | Icono del minimapa |
| `docs/ADR-0001-motor-v2.md` | Diseño del motor |

## Créditos

Por **akz**. Basado en *Supasensory AH Sniper 0.28.4* (licencia MIT, ver
`LICENSE.txt`).

---

## English

akz**SNIPER** is a commodity auction house sniper for **WoW Forever**
(`## Interface: 16001`). It watches the items you choose and buys as soon as a
listing appears **below your max price**, with one key press per purchase (the game
requires a press for each buy; the addon never buys on its own). It keeps a book of
what you buy and sell: profit per day and per item.

- `/akz` or the minimap icon opens the window. **F11** starts / stops,
  **SPACE** (configurable) checks the price and buys if it is still within your max.
- **Edit**: tick items and type their max price per unit (`2s55c`, `3s`, `80c`).
  Modes 1-6 watch exactly those items; **All** watches every active item, your
  priority list first.
- **Profiles**, **Options** (buying limits, gold reserve, buy key, batches, sharp
  drops, auto max, sounds, minimap icon, language) and **History** (day by day,
  unsold stock, gold check, estimated profit).
- Never pays a unit above your max; respects your gold reserve and limits.
- Language follows the game client; force Spanish or English in Options (applies on
  `/reload`).
