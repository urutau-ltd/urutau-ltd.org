---
description: Crea un articulo nuevo con nyc
---

Crea un articulo nuevo a partir de: $ARGUMENTS

1. Verifica que estas dentro del guix shell (`maak env`).
2. Ejecuta `maak nyc -- add post "$ARGUMENTS"` (usa `--section` para essays,
   news o tutorials).
3. Lee el `content/blog/articles/<seccion>/<slug>.org` generado y completa
   `#+description`, `#+keywords`, `#+author`, `#+date` y `#+sample` como en los
   articulos existentes.
4. No escribas el cuerpo: deja `* Título` para que el autor lo redacte.
5. Deja un outline de solo títulos y un abstract que el autor deberá borrar.
   solo sirve como "kickstarter" para comenzar a escribir el artículo a partir
   de un esqueleto.
