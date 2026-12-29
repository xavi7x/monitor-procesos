# Monitor de Procesos

App chica para la barra de menú del Mac. Muestra el uso de procesador y memoria, lista lo que más
consume con nombres que se entienden, deja detener un proceso con confirmación y explica con IA
qué es cada uno y si es seguro cerrarlo.

<p align="center">
  <img src="Recursos/capturas/por-procesador.webp" width="400" alt="El menú del monitor ordenado por procesador, con la explicación de un proceso del sistema abierta">
  <img src="Recursos/capturas/por-memoria.webp" width="400" alt="El menú del monitor ordenado por memoria, con las apps que más ocupan">
</p>

- Vive en la barra de menú, sin ventana ni ícono en el Dock.
- No pide contraseña de administrador ni usa `sudo`.
- No tiene dependencias: es Swift y SwiftUI, compilado con las herramientas de línea de comandos.
- No envía nada fuera del equipo, salvo cuando pides una explicación a un asistente en línea
  (ver [Explicar con IA](#explicar-con-ia)).

## Requisitos

- Mac con Apple Silicon y macOS 14 o superior.
- Las herramientas de línea de comandos de Apple. No hace falta Xcode. Si no las tienes:

```bash
xcode-select --install
```

## Instalarlo

Clona el repositorio y, dentro de su carpeta:

```bash
./instalar.sh
```

Compila, copia la app a `~/Applications/Monitor de Procesos.app` y la abre. El ícono queda arriba a
la derecha: un chip con el porcentaje de procesador y otro con el de memoria. Se pone naranja o rojo
(y cambia el ícono) cuando la carga pasa el umbral.

Para abrirlo otra vez después de pulsar **Salir**: búscalo en Spotlight como "Monitor de Procesos",
o haz doble clic en la app en la carpeta Aplicaciones de tu carpeta personal, o

```bash
open ~/Applications/Monitor\ de\ Procesos.app
```

Si ya estaba corriendo, abrirlo de nuevo muestra su menú. Con **Abrir al iniciar sesión** encendido
vuelve solo cada vez que entras al Mac.

## Usarlo

Clic en el ícono para ver las 8 filas más pesadas, por procesador o por memoria.

- Una app aparece junta con sus ayudantes (por ejemplo un navegador con todas sus pestañas). La
  flecha muestra cada proceso.
- Un `node` dice de qué es: `vitest run en arreglo-login`, `next dev en mi-proyecto` con su puerto.
- Lo que pertenece a una sesión de Claude Code sale marcado en naranja, con el nombre de su carpeta
  de trabajo, para que no cortes por error una tarea que un agente tiene a medias.
- La **x** detiene. Siempre pide confirmación. Primero cierra de forma amable; solo si a los 5 segundos
  no respondió ofrece **Forzar cierre**, y no fuerza si no lo pulsas.
- El **candado** significa que no se ofrece detener: procesos del sistema (`kernel_task`,
  `WindowServer`, `launchd`, `trustd`, Spotlight, Finder, etc.) y los que no son tuyos.
- Las **chispas** explican la fila: qué es ese proceso y si es seguro cerrarlo.
- Si la lista no cabe en la pantalla (una app con muchos procesos desplegada), se desplaza.
- Abajo dice cuánto gasta el propio monitor.

## Explicar con IA

El botón de las chispas pregunta a un asistente qué es el proceso de esa fila y qué pasa si lo
cierras. El monitor no guarda claves ni pide iniciar sesión: usa lo que ya tengas en el equipo.

| Asistente | Qué necesita | Sale del equipo |
|---|---|---|
| Modelo local de Apple | macOS 26 o superior con Apple Intelligence encendido | No |
| Claude | El programa de terminal `claude` con sesión iniciada (`claude`, luego `/login`) | Sí |
| Gemini | El programa de terminal `gemini` con sesión iniciada | Sí |
| Codex (ChatGPT) | El programa de terminal `codex` con sesión iniciada (`codex login`) | Sí |

- Se elige solo el primero que esté listo. Si hay más de uno, abajo aparece **Explicar con** para cambiarlo.
- Con un asistente en línea, la primera vez se muestra exactamente qué se va a enviar y hay que
  aceptarlo. Se envía el nombre de la fila, la ruta del programa, el comando (solo de herramientas
  y procesos sueltos), el uso y los puertos. La carpeta personal viaja como `~` y lo que parece una
  clave se tapa. Ese filtro es prudente, no una garantía.
- Nada se envía sin que pulses las chispas. La respuesta queda guardada mientras la app siga
  abierta, así que volver a pulsar no consulta de nuevo.
- La explicación es una opinión y puede equivocarse. No cambia qué se puede detener: lo del candado
  sigue con candado.
- El asistente corre sin herramientas, en una carpeta vacía y con un entorno mínimo: solo responde texto.

Estado de las pruebas: el modelo local de Apple está probado y responde en unos 2 segundos; es un
modelo chico, explica bien lo conocido y es vago con procesos poco comunes. El camino de Claude
está probado solo hasta el aviso de "sin sesión iniciada". Las llamadas a Gemini y Codex están
escritas según su documentación y todavía no se han probado con una sesión real.

## Apagarlo

- Cerrarlo: botón **Salir** del menú.
- Que no abra al iniciar sesión: interruptor **Abrir al iniciar sesión** del menú, o

```bash
~/Applications/Monitor\ de\ Procesos.app/Contents/MacOS/MonitorProcesos --login-off
```

También se puede quitar en Ajustes del Sistema > General > Ítems de inicio.

## Desinstalarlo

```bash
./desinstalar.sh
```

Apaga el inicio automático, cierra la app, la borra de `~/Applications` y borra sus preferencias.
La carpeta del código queda; bórrala a mano si tampoco la quieres.

## Qué hace para no romper nada

- Nunca ofrece detener procesos del sistema ni procesos de otro usuario.
- Antes de cada señal vuelve a comprobar que el proceso sigue siendo el mismo (mismo número y
  misma hora de inicio), para no detener otro que haya reutilizado ese número.
- Nunca fuerza un cierre por su cuenta: el forzado es un segundo botón, con su propio aviso.
- Si una app tiene cambios sin guardar, el cierre amable la deja preguntando. El monitor lo dice y
  espera.

## Arranque al iniciar sesión

Usa el interruptor propio de macOS (`SMAppService`), el mismo de Ítems de inicio. Funciona con la
firma local de la app y sigue activo después de reinstalar.

Si en tu equipo no funcionara, hay un respaldo ya escrito: un agente de inicio clásico
(`~/Library/LaunchAgents/local.monitor-procesos.plist`). Se activa cambiando `mode` a `.agent` en
`Sources/LoginItem.swift` y corriendo `./instalar.sh`.

## Qué tan liviano es

Como referencia, en un MacBook Pro con M3 Pro y unos 900 procesos:

- Menú cerrado: cerca de 0,2% a 0,4% de un núcleo. Solo lee los totales cada 10 segundos.
- Menú abierto: cerca de 3% de un núcleo propio, más unos 2,5% de `ps` y `top`. Se actualiza cada 2 segundos.
- Memoria: unos 50 MB.

## Comandos útiles

Todos sobre `~/Applications/Monitor de Procesos.app/Contents/MacOS/MonitorProcesos`:

| Opción | Qué hace |
|---|---|
| `--estado` | Dice si el ícono está visible, qué muestra, dónde quedó el menú y cuánto ha gastado |
| `--abrir`, `--cerrar` | Abre o cierra el menú |
| `--expandir` | Despliega todas las filas, o las recoge; con `--estado` sirve para ver que el menú sigue dentro de la pantalla |
| `--login-status`, `--login-on`, `--login-off` | Inicio automático |
| `--dump 3` | Imprime la lista en texto, para comparar con `top` |
| `--ia` | Dice qué asistentes hay en el equipo |
| `--ia 1234 apple` | Muestra qué se enviaría sobre el proceso 1234 y la respuesta real (`apple`, `claude`, `gemini` o `codex`) |
| `--selftest` | Pruebas de nombres, agrupación, bloqueos y de lo que se envía a la IA |
| `--prueba-detener`, `--prueba-botones` | Prueban detener y explicar con procesos que la propia prueba arranca (la de botones tarda unos 3 minutos) |

Las pruebas nunca detienen un proceso que no hayan arrancado ellas mismas.

## Límites que conviene saber

- Solo para Apple Silicon. El script compila para `arm64`; en un Mac con Intel habría que cambiar
  el destino en `compilar.sh`, y eso no está probado.
- Sin administrador, macOS solo entrega el consumo de tus propios procesos. El de los procesos del
  sistema sale de `ps` (procesador) y de `top` (memoria real y `kernel_task`). `top` es caro, así que
  corre al abrir el menú, 5 segundos después y luego cada 30: `kernel_task` aparece a los 5 segundos
  y su cifra es el promedio del último tramo.
- Detener una fila de herramienta le pide cerrar al proceso principal. Si deja hijos vivos, lo avisa y
  ofrece forzarlos.
- La app va firmada solo de forma local. Para repartir la app ya compilada a otras personas haría
  falta una cuenta de desarrollador de Apple y notarizarla; lo simple es que cada quien la compile
  con `./instalar.sh`.
- La interfaz está en español.

## Ajustes

Umbrales, intervalos, cantidad de filas y la lista de procesos del sistema están en
`Sources/Config.swift`. Después de cambiar algo: `./instalar.sh`.

## Cómo está hecho

Swift y SwiftUI, compilado con `swiftc` (`compilar.sh`). Sin dependencias.

- `ProcSampler.swift`: lee los procesos y calcula el consumo.
- `Describer.swift`: nombres, agrupación y qué queda bloqueado.
- `Stopper.swift`: detener, con las comprobaciones antes de cada señal.
- `Explainer.swift`: la explicación con IA (qué asistentes hay, qué se envía y cómo se pregunta).
- `Model.swift`, `Views.swift`, `StatusItem.swift`: estado, menú e ícono.
- `Recursos/`: el ícono de la app (`AppIcon.icns`) y las capturas de este documento. Para cambiar
  el ícono, edita `dibujar-icono.swift` y corre `Recursos/hacer-icono.sh`.

## Licencia

MIT. Puedes usarlo, modificarlo y compartirlo manteniendo el aviso de autoría. Se entrega sin
garantía: revisa siempre qué proceso vas a detener. El texto completo está en `LICENSE`.
