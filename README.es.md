<div align="center">
<img width="160" alt="Icono de PodLine" src="docs/icon.png">
</div>

# PodLine

[English](README.md) · Español · [Русский](README.ru.md)

Una app muy sencilla para la barra de menús de macOS que reproduce todo el sonido del Mac en un HomePod con poca latencia. En mi HomePod mini son unos 110 ms. El AirPlay normal tarda [2 segundos en macOS 26](https://github.com/ksha23/preroll) y [unos 350 ms en macOS 27](https://github.com/music-assistant/airplay-cli/issues/102#issuecomment-6669752095), si el HomePod también tiene el software 27.

- Estéreo sin pérdida de 16 bits/44,1 kHz por AirPlay 2
- Sin controlador de audio y sin contraseña de administrador (salvo para el arreglo opcional del Wi-Fi)
- Las teclas de volumen del Mac controlan el HomePod
- La parte superior del HomePod brilla con la música en uno de ocho juegos de colores, y al tocarla se pausa el reproductor del Mac
- El menú muestra tus altavoces en su color real
- Uno o varios altavoces a la vez: HomePod, HomePod mini, HomeView y otros altavoces AirPlay 2 que se enlazan sin código
- Inglés, español y ruso

<img width="820" alt="Menú de PodLine con uno, dos y cuatro altavoces" src="docs/menu.png">

## Instalación

1. Descarga la última versión de la página [Releases](https://github.com/Renset/PodLine/releases) y muévela a Aplicaciones.
2. Abre PodLine y haz clic en el icono del HomePod en la barra de menús.
3. Activa el interruptor. macOS te pedirá acceso a la red local y al audio del sistema.

Los altavoces del Mac quedan en silencio mientras PodLine está activo. Cuando lo desactivas, vuelven el sonido y el volumen anterior.

Necesita macOS 14.4 o posterior. En la app Casa, el acceso a los altavoces debe estar abierto a cualquiera en la misma red.

## Latencia

El control tiene seis posiciones, de 100 a 270 ms. Deciden cuánta reserva guarda el HomePod. Los valores de la tabla están medidos con un micrófono, desde una app en el Mac hasta el sonido en la habitación (los altavoces del propio MacBook dan 17 ms):

| Latencia | Cortes |
|---|---|
| 100 ms (la más rápida) | demasiado rápido para mi HomePod mini, se pierde cerca de una cuarta parte del sonido |
| 110 ms | bajadas raras de 5 ms |
| 125 ms (por defecto) | ninguno con AirDrop desactivado |
| 200 ms | ninguno, incluso con AirDrop activo |

Con el Mac ocupado (una compilación y un análisis del antivirus a la vez) también hubo bajadas breves a 110 y 125 ms.

Sirve para música y vídeos. Para llamadas también debería bastar, pero no lo he probado bien. Para juegos rápidos o para tocar un instrumento sigue siendo demasiado. También intenté bajar de 100 ms sin cortes, pero nada funcionó: los detalles están en [docs/measurements.md](docs/measurements.md) (en inglés).

## Arreglar el Wi-Fi de macOS

AirDrop, Handoff y servicios similares hacen que el Wi-Fi salga de su canal más o menos una vez por segundo. La conexión se para 60-90 ms y, con latencia baja, se oye.

Este interruptor los mantiene desactivados mientras PodLine está abierto. La idea viene de mi otra app, [linkq](https://github.com/Renset/linkq). La primera vez, macOS te pide la contraseña para instalar un pequeño servicio auxiliar.

Nota: mientras esté activado, es posible que no funcionen AirDrop, Handoff, el desbloqueo con el Apple Watch ni la búsqueda de dispositivos AirPlay.

## Luz y toque

La luz necesita Sound Glow: actívalo para el HomePod en la app Casa (software 27.2 o posterior en el HomePod). El HomePod toma los colores de la portada del álbum, pero macOS no da la portada a otras apps. Por eso PodLine envía su propia imagen. En el menú la luz tiene un solo interruptor. El botón redondo de al lado abre los colores: ocho juegos, brillo, saturación y un cambio automático cada 10 segundos, 30 segundos, minuto o 5 minutos. El HomeView y el primer HomePod grande no tienen Sound Glow.

Un toque en la parte superior pausa la música y la reanuda; un doble toque pasa a la siguiente canción. Funciona con los reproductores que responden a las teclas multimedia del Mac. Lo probé con TIDAL.

## Si PodLine pierde el altavoz

A veces macOS no deja a PodLine usar la red local, aunque en los ajustes el acceso aparezca permitido. Me pasó cuando tenía varias copias de la app en el Mac: macOS las confunde. PodLine te avisa cuando ocurre y muestra un botón que abre los ajustes. Ve a Privacidad y seguridad > Red local y después:

- Si hay un solo PodLine en la lista, desactívalo y vuelve a activarlo.
- Si hay varios, quítalos todos con el botón − (macOS 27.2 o posterior) y permite el acceso cuando macOS lo pida de nuevo.

Si no ayuda, reinicia el Mac.

## Lo que no pude probar

Solo tengo un HomePod mini (1.ª generación). Varios altavoces funcionan en pruebas con altavoces simulados, donde los dos reproducen el mismo sonido en el mismo momento, pero no lo he escuchado con altavoces reales. Lo mismo pasa con el HomePod grande, el HomeView y los altavoces de otras marcas. Los valores de latencia son solo para el HomePod mini. En un par estéreo, PodLine no separa los canales izquierdo y derecho.

Si tienes un equipo así, abre un issue y cuéntame cómo funciona.

## Compilación

Necesitas Xcode 27 o sus herramientas de línea de comandos:

```
./build.sh
Tests/run.sh
```

`build.sh` firma la app con tu Developer ID, si está en el llavero. Las pruebas no hacen ruido y no necesitan un HomePod. El arreglo del Wi-Fi y las actualizaciones solo aceptan mi firma, así que para tus propias versiones cambia el equipo en `Shared/HelperProtocol.swift` y en los dos archivos `Info.plist`.

Los altavoces del menú están hechos en Blender con un [script](tools/speakers.py), a partir de medidas públicas y fotos.

## Licencia

MIT. Consulta [LICENSE](LICENSE) y, para los proyectos que me ayudaron con el protocolo, [THIRD_PARTY.md](THIRD_PARTY.md).

PodLine no está afiliado a Apple. HomePod, HomeView, AirPlay y AirDrop son marcas de Apple Inc.
