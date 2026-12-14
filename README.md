# SentryBox

**Tus servidores Linux y Windows, desde la Mac, en una sola app.** Terminal SSH, archivos con editor,
pantalla remota VNC, escritorio remoto RDP, monitor en vivo y alertas en la barra de menús.

SentryBox nació para el día a día de quien administra unos cuantos servidores (de una empresa, de
clientes o de casa) y está cansado de saltar entre la terminal, un cliente SFTP, un visor VNC, la app
de escritorio remoto y una consola de monitoreo. Aquí cada servidor es una tarjeta: ves si está en
línea y cómo va de CPU, RAM y disco, y con un clic abres lo que necesites. Las contraseñas se guardan
solo en el Llavero de macOS.

App nativa (SwiftUI) para macOS 15 o posterior, de código abierto (GPL-3.0).

**¿Usas Windows?** También está [SentryBox para Windows](https://github.com/tonyreeldev/sentrybox-windows)
(instalador en sus [Releases](https://github.com/tonyreeldev/sentrybox-windows/releases)), con la misma lista de servidores.

![Ventana principal: lista de servidores con su estado y el monitor de un servidor Linux](docs/capturas/principal.png)

| Servidor Windows con OpenSSH | Base de datos con la RAM en ámbar (más del 75 %) |
|---|---|
| ![Monitor de un servidor Windows](docs/capturas/windows.png) | ![Monitor de un servidor de base de datos](docs/capturas/base-de-datos.png) |

**Inicio:** panel de la flota: cifras (servidores, en línea, sin respuesta, críticos), lo que necesita
atención y una tarjeta por servidor SSH en línea con CPU, RAM y disco en vivo.

![Inicio: cifras, servidores que necesitan atención y tarjetas con CPU, RAM y disco](docs/capturas/inicio.png)

*Capturas hechas con el modo demostración: servidores ficticios.*

## Qué hace

- **Terminal SSH** en pestañas, con el `ssh` de macOS (claves, agente, ProxyJump, contraseñas desde el
  Llavero) y confirmación de la huella de cada servidor.
- **Archivos y editor** por SFTP: navegar, subir arrastrando, descargar, editar con coloreado de
  sintaxis y **respaldos automáticos** de cada archivo que guardas.
- **Pantalla remota VNC integrada** (con copiar y pegar, y RealVNC cifrado con RA2) y **escritorio
  remoto RDP** con Windows App.
- **Monitor:** CPU, RAM, discos y procesos de Linux y Windows, por la misma conexión SSH, sin instalar
  nada en el servidor.
- **Alertas:** los servidores marcados con «Vigilar» avisan con notificaciones de macOS y un icono en
  la barra de menús.
- **Importar** desde `~/.ssh/config`, Tabby, claves de PuTTY o una nota de texto.
- Lista compacta con grupos (los que no responden, arriba en «Sin conexión»), filtros (en línea /
  sin señal, SSH / VNC / RDP) y búsqueda rápida (⌘K).

## Instalar

**Descargar:** en [Releases](../../releases) baja `SentryBox.zip`, descomprímelo y arrastra
`SentryBox.app` a Aplicaciones. Como la app no está firmada por un desarrollador registrado en Apple,
la primera vez macOS no la abre: ve a Ajustes del Sistema → Privacidad y seguridad y pulsa **Abrir
igualmente** (macOS 15 ya no lo permite con clic derecho → Abrir). Al guardar la primera contraseña, macOS pedirá permiso
para el Llavero: elige **Permitir siempre**.

**Actualizaciones automáticas** (desde la 1.0.4): SentryBox busca al abrir y cada 24 h una versión
nueva en estas Releases, la descarga sola y la instala **al cerrar la app** (o al momento con
«Reiniciar y actualizar» en Ajustes). Antes de instalar comprueba que la descarga esté firmada con el
mismo certificado que la app que tienes; si no, la descarta. Se apaga en Ajustes → Actualizaciones, y
«SentryBox → Buscar actualizaciones…» busca en el momento. Si compilas la app tú mismo, con tu propio
certificado, no se actualiza desde aquí.

**Compilar** (Swift 6.1; bastan las Command Line Tools, no hace falta Xcode):

```sh
scripts/create-signing-cert.sh   # una sola vez: certificado propio "Sentrybox Dev" en el Llavero
swift test                       # pruebas
scripts/build-app.sh             # arma y firma dist/SentryBox.app
open dist/SentryBox.app
```

La firma propia hace que el Llavero reconozca la app entre compilaciones, así no vuelve a pedir
permiso para leer cada contraseña. El certificado no se marca como de confianza en el sistema
(no hace falta para firmar). Opcional: Homebrew, para instalar Windows App (RDP) o un visor VNC externo.

Nota: se usa SwiftTerm 1.21.0 porque la serie 1.99.x exige Swift 6.2.

**Modo demostración:** `SENTRYBOX_DEMO=1 dist/SentryBox.app/Contents/MacOS/Sentrybox` abre la app con
servidores ficticios y un monitor simulado, sin tocar tu lista, el Llavero ni la red
(`scripts/capturas.sh` hace las capturas de este README así).

## Primer uso

- **+** en la barra: Linux por SSH (⌘N), Windows por VNC, Windows por RDP, «Desde archivo SSH…»,
  «Importar config SSH…» y terminal local (⌘T).
- **Desde archivo SSH** acepta una clave privada o `.pub`, una clave `.ppk` de PuTTY, el
  `config.yaml` de Tabby, un `~/.ssh/config` o una nota de texto, y llena IP, usuario, puerto y
  clave con lo que encuentre (en una clave usa su comentario `usuario@host` y los perfiles de
  `~/.ssh/config` o Tabby que la usan).
- **Probar conexión** (en el formulario) dice qué falla: nombre que no se encuentra, puerto cerrado,
  sin respuesta, algo que no es SSH/VNC, clave con frase o rechazada. Con contraseña no la envía:
  prueba hasta el saludo SSH.
- **⌘K** busca un servidor por nombre, IP o grupo: ⏎ lo muestra (o su pestaña abierta), ⌘⏎ conecta.
- **Primera conexión SSH:** SentryBox muestra la huella del servidor antes de confiar en él. Si la
  huella cambia, avisa y no conecta hasta que la aceptes.

## VNC y RDP

- **VNC integrado (predeterminado):** la pantalla remota se abre en una pestaña de SentryBox, sin
  otra app. Contraseña del Llavero (o se pide una vez, sin gastar un intento del servidor),
  **copiar y pegar** en los dos sentidos (⌘C/⌘V se traducen a Ctrl+C/Ctrl+V; texto con tildes y
  ñ con el portapapeles ampliado), «Enviar portapapeles como texto escrito», Ctrl+Alt+Supr (⌃⌥⌦),
  Ajustar o 1:1, calidad (automática/máxima/rápida), pantalla completa y ventana propia. «Máxima», y
  «automática» en la red local, envían la imagen sin pérdida (sin JPEG); JPEG solo en conexiones lentas.
  Funciona con TightVNC, UltraVNC, TigerVNC y similares (seguridad «ninguna», contraseña clásica y
  Tight). La sesión **no va cifrada** (candado abierto en la barra): úsalo en la red local o por VPN.
- **RealVNC Server** también se abre en la pestaña, con su cifrado **RA2** (AES de 128 o 256 bits;
  candado cerrado en la barra). La primera vez se muestra la huella del servidor para confirmarla; se
  guarda en `~/Library/Application Support/Sentrybox/vnc_known_hosts`. Si la clave cambia, la conexión
  se detiene con un aviso, como con las huellas SSH. El usuario solo se pide si el servidor usa cuentas
  del sistema. RA2 está reimplementado en Swift estudiando el código libre de TigerVNC.
- Cada servidor puede fijar otro visor (Compartir pantalla, TigerVNC, Screens, RealVNC); en Ajustes
  se elige el predeterminado. La contraseña solo se pasa a Compartir pantalla; los demás la piden.
- **RDP:** se genera un `.rdp` y se abre con **Windows App**; ella pide la contraseña la primera
  vez y puede recordarla.
- Si falta Windows App, SentryBox ofrece instalarla con Homebrew en una pestaña de terminal (y
  Homebrew antes, con su instalador oficial, si no está; pide la contraseña de administrador).
  Al terminar abre el escritorio remoto que habías pedido.

La primera vez que se abre, SentryBox muestra una bienvenida con los permisos que pedirá macOS
(Llavero, red local, huella de cada servidor, instalaciones). Se puede volver a ver en Ayuda.

## Archivos y editor

Solo en servidores con SSH: botón **Archivos** en la tarjeta del servidor (o «Abrir archivos» en el
menú contextual). Abre una pestaña con el explorador del servidor por SFTP, usando la misma conexión
que la terminal (si no hay terminal abierta, SentryBox abre la conexión en segundo plano).

- Navegar (atrás, adelante, inicio, carpeta superior, ruta editable), ordenar por nombre, tamaño o
  fecha, ver permisos. Los archivos ocultos (`.env`) se muestran.
- Descargar a `~/Descargas` (sin sobrescribir: `a (2).txt`), subir con el botón o arrastrando desde
  el Finder (pregunta antes de reemplazar), renombrar, borrar (con confirmación), nueva carpeta,
  nuevo archivo (`.env*`, `*.key` y `*.pem` se crean con permisos `0600`).
- Los archivos de texto se abren en el editor: coloreado de sintaxis (YAML, `.env`, JSON, shell,
  Dockerfile, conf/ini, Markdown, JS/TS, Python, SQL, XML/HTML, PowerShell), números de línea,
  buscar (⌘F), guardar (⌘S). Respeta la codificación (UTF-8, con o sin BOM, Latin-1) y los finales
  de línea (LF/CRLF). Binarios y archivos de más de 5 MB se ofrecen para descargar.
- **Respaldos:** cada vez que guardas, la versión anterior queda como `archivo.bak`, con los mismos
  permisos; se guardan las 5 últimas (`.bak`, `.bak.1` … `.bak.4`). El panel Respaldos permite
  compararlas con el editor o restaurarlas (sin guardar hasta que pulses Guardar).
- Si el archivo cambió en el servidor desde que lo abriste, SentryBox no lo pisa: muestra las
  diferencias y deja elegir. Tu texto se queda en el editor.
- Sin `sudo`: solo se puede editar lo que el usuario de SSH puede escribir.
- La primera vez que te conectas a un servidor, la huella se confirma en la terminal; después
  Archivos se abre sin preguntar.

## Monitor

Solo en servidores con SSH (Linux o Windows con OpenSSH). Mientras tengas abierta la terminal o
Archivos de un servidor, SentryBox lee cada 5 segundos, por esa misma conexión, un script de solo
lectura: CPU, RAM, swap, discos, carga (Linux), tiempo encendido y los 10 procesos que más gastan.
Sin terminal, el monitor también se enciende con una conexión de fondo (nunca pide contraseñas ni
confirma huellas por su cuenta): mientras **Inicio** está a la vista, para los servidores SSH en línea
con la huella ya confirmada («Pausar monitoreo» la cierra), o a mano con el botón 〰 de cada servidor.
Sin datos frescos, el monitor muestra el último dato en gris.

- **Inicio:** cada servidor SSH en línea es una tarjeta con el mini gráfico de CPU de los últimos
  ~2 minutos, la barra de RAM y el anillo del disco más lleno. Ámbar por encima del 75 %, rojo por
  encima del 90 %; «Críticos» cuenta los que pasan del 90 % o tardan 120 ms o más.
- **Barra lateral:** una fila por servidor con el punto de estado y una sola etiqueta: latencia, el
  aviso más grave («Disco 94%») o «Sin señal». Al pasar el ratón, «Conectar» y el botón 〰 del monitor.
- **Tarjeta del servidor:** gráficos de CPU y RAM de los últimos 10 minutos, todos los discos y la
  lista de procesos (ordenable por CPU o RAM; solo lectura, no se pueden terminar).
- **Vigilar** (en Editar → SSH): mantiene una conexión propia y lee el monitor cada minuto aunque no
  tengas la terminal abierta. Necesita que la huella del servidor ya esté confirmada. Los servidores
  vigilados son los que envían alertas (ver abajo).
- **Windows sin SSH:** la tarjeta ofrece «Cómo activarlo», con las órdenes de PowerShell para
  Windows Server 2019+, Windows 10 y 11 (y el instalador oficial para Server 2016 y anteriores) y un
  botón para comprobar el puerto 22.
- El historial se guarda solo en memoria (se pierde al cerrar la app).

## Alertas

Solo de los servidores con **Vigilar**. SentryBox pone un icono en la barra de menús con el estado de
cada servidor vigilado y avisa con una notificación de macOS cuando:

| Aviso | Empieza | Se resuelve |
|---|---|---|
| Disco lleno | algún disco pasa del 90 % | todos ≤ 85 % |
| CPU alta | más del 90 % durante 5 minutos seguidos | ≤ 80 % |
| RAM alta | más del 90 % durante 5 minutos seguidos | ≤ 80 % |
| No responde | 3 minutos sin poder leer el servidor | vuelve a responder |

- Una notificación al empezar y otra al resolverse; si el mismo aviso va y viene, como mucho una cada
  30 minutos. Un pico de un instante no avisa, ni el hueco cuando la Mac estuvo dormida.
- El permiso de notificaciones se pide la primera vez que marcas un servidor con Vigilar. Si lo niegas,
  los avisos siguen visibles en el menú.
- Clic en la notificación: abre SentryBox con ese servidor.
- **Cerrar la ventana** con servidores vigilados deja SentryBox en la barra de menús (sin Dock) y sigue
  vigilando; **⌘Q** deja de vigilar. «Silenciar avisos» los mantiene solo en el menú.
- **Abrir al iniciar sesión** (en el menú o en Ajustes, desactivado por defecto): con servidores
  vigilados arranca solo en la barra de menús.

## Seguridad

- Contraseñas solo en el Llavero de macOS (una sola entrada para todas); nunca en archivos, argumentos
  ni registros. Las de SSH se entregan a `ssh` con un pequeño ayudante (`SSH_ASKPASS`) que solo responde
  a la pregunta de contraseña del servidor esperado.
- Huellas SSH y VNC confirmadas por ti la primera vez; si cambian, no conecta.
- El monitor solo lee (no instala nada ni ejecuta órdenes con permisos de administrador).
- Las actualizaciones solo se instalan si están firmadas con el mismo certificado que la app instalada.

## Limitaciones

- Sin túneles. El monitor no guarda historial entre sesiones.
- Las alertas funcionan mientras SentryBox está abierto (en ventana o en la barra de menús).
- Archivos: sin `sudo`, sin barra de progreso en las transferencias; con bastión (ProxyJump) hace
  falta tener abierta antes la terminal del servidor.
- ProxyJump con contraseña en el salto no está soportado (el salto debe usar clave o agente).
- RDP se abre en Windows App.
- Del `~/.ssh/config` se importan los bloques `Host` concretos (siguiendo los `Include`); `Host *` y
  `Match` se ignoran. Si un host ya existe en la lista sin SSH (misma dirección o nombre), se le añade
  el SSH conservando su VNC/RDP; el sistema (Linux o Windows) se detecta por el saludo SSH.

## Ideas para el futuro

- **PM2** en servidores Linux: lista de procesos, iniciar/detener/reiniciar, logs y aviso si un proceso cae.
- Túneles SSH (`-L`/`-R`) con interruptor y elegir el bastión de la lista.
- Avisos por Telegram o ntfy.

## Apoyar el proyecto

Si SentryBox te ahorra tiempo, puedes invitarme un café en [Ko-fi](https://ko-fi.com/tonyreel). ☕

## Licencia

GPL-3.0. Ver [LICENSE](LICENSE).
