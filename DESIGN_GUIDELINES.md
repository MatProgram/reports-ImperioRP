# Directrices de Diseño y Arquitectura — `reports-system`

> Guía de referencia para desarrolladores y asistentes de IA que modifiquen este resource en el futuro.

---

## 1. Identidad Visual y Layout (NUI)

- **Proporción del panel**: Rectángulo `16:9` centrado (`width: 92vw; max-width: 1520px; aspect-ratio: 16 / 9; max-height: 90vh;`).
- **Transparencia y opacidad**: Fondo principal oscuro azul marino (`--bg-window: rgba(20, 24, 38, var(--win-opacity))`, default `0.94` configurable en **SETTINGS**) con `backdrop-filter: blur(6px)`. Superficies internas en `--bg-surface: rgba(11, 14, 24, 0.86)`.
- **Coherencia ("one choice per axis")**:
  - **Radio único**: `--radius: 3px` en tarjetas, botones, inputs, switches y dropdowns. No mezclar con píldoras (`999px`) ni radios grandes, salvo los botones circulares de esquina (`.corner-btn`, `50%`).
  - **Paleta sobria**: Evitar botones de colores chillones. Usar `--bg-surface` / `#0d1018` con bordes `--border-subtle` / `--border-strong`. Reservar rojo apagado (`--accent-danger`) para acciones destructivas (`CERRAR TICKET`, `REINICIAR REPORTES`) y amarillo (`--accent-warn: #e5c158`) exclusivamente para el estado `"Un Staff Lo esta Atendiendo.."` y alertas de atención.
  - **Alturas consistentes**: Inputs y botones principales (`ui-input`, `ui-btn`) en `34px`; botones secundarios de acción en `32px`.
  - **Sin iconos decorativos ni emojis**: No usar emojis como iconos de UI ni iconos `(i)` redundantes junto a títulos. Usar SVG monocromáticos con `currentColor` cuando sea estrictamente necesario.

---

## 2. Controles y Componentes Prohibidos / Permitidos

- **Prohibido usar controles nativos del navegador**: Nunca usar `<select>`, `<input type="checkbox">` ni `<input type="time">`.
- **Usar siempre los componentes custom del sistema**:
  - Dropdowns: `.custom-select` + `.custom-select-trigger` + `.custom-select-menu`.
  - Switches deslizables: `.ui-switch` con `role="switch"` y `aria-checked="true|false"`.
  - Sliders: `.ui-slider` con variables de estilo propias.
  - Alternables: `.segmented-control` + `.seg-btn`.
- **Creación de tickets unificada**: Todos los tipos de reporte (`ayuda`, `incumplimiento`, `cheater`) se crean desde el mismo bloque `CREAR REPORTE` sin abrir modales desplegables. Si el tipo requiere objetivo, mostrar `#inlineTargetPicker` inline.

---

## 3. Animaciones y Rendimiento

- **Solo propiedades GPU-composited**: Animar únicamente `transform` y `opacity` (`140ms–200ms` con `cubic-bezier(0.16, 1, 0.3, 1)`).
- **Accesibilidad de movimiento**: Mantener siempre `@media (prefers-reduced-motion: reduce)` al final de `style.css`.
- **Optimización DOM**:
  - Usar `DocumentFragment` al renderizar tablas/listas (`supportTableBody`, `miniTicketsList`, etc.).
  - Aplicar `debounce()` en todos los inputs de búsqueda que disparen `nuiFetch`.
  - Envolver botones con llamadas `nuiFetch` críticas en `withButtonLoading(btn, fn)` para evitar envíos duplicados.

---

## 4. Accesibilidad (WCAG 2.2 AA)

- Todos los elementos interactivos no nativos (`<div>` clickeables) deben registrarse con `makeKeyboardClickable(el, fn)` (`tabindex="0"`, `role`, soporte `Enter`/`Space`).
- Mantener `:focus-visible` visible (`outline: 2px solid var(--accent-primary); outline-offset: 2px;`).
- Mantener `role="tablist"`, `role="tab"`, `aria-selected`, `aria-expanded` y `aria-live="polite"` en alertas y chat.
- Contraste mínimo `4.5:1` para texto normal (placeholders con `--text-placeholder: #8b93a7`).

---

## 5. Reglas de Arquitectura y Seguridad (Lua / SQL)

- **Validación 100% server-side**: Nunca confiar en flags enviados desde el NUI/cliente. Validar siempre en servidor contra `ESX.GetPlayerFromId(src).getGroup()` y `Config.Rangos`:
  - `IsStaff(src)`: acceso a `SOPORTE` (vista staff), `HISTORIAL`, `ESTADISTICAS` y `SETTINGS`.
  - `IsHighStaff(src)`: acceso a `ADMINISTRACION`.
  - `CanResetData(src)` (`puedeReiniciar = true`): único autorizado a reiniciar reportes o chat interno de staff.
- **SQL parametrizado**: Usar exclusivamente `MySQL.Async.*` con parámetros `@param`. Nunca concatenar entradas de usuario en queries.
- **Anti-XSS**: Todo texto proveniente de jugadores o base de datos debe pasar por `escapeHtml()` antes de insertarse vía `innerHTML` en `app.js`.
- **Modo Preview**: `app.js` incluye `mockPreviewResponse` cuando `typeof window.invokeNative === 'undefined'` para previsualizar `html/index.html` directo en navegador sin romper FiveM.
- **Sincronización**: Si editas `reports-system/`, recuerda sincronizar los cambios hacia `server-data/resources/[local]/reports-system/`.
