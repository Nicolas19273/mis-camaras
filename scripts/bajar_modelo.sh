#!/usr/bin/env bash
# Baja el detector de personas y animales (EfficientDet-Lite0, COCO) a
# assets/models/ y lo agrega al pubspec. Se corre dentro de la carpeta app/.
set -euo pipefail

mkdir -p assets/models
MODELO=assets/models/detector.tflite
for url in \
  "https://storage.googleapis.com/mediapipe-models/object_detector/efficientdet_lite0/int8/latest/efficientdet_lite0.tflite" \
  "https://storage.googleapis.com/mediapipe-models/object_detector/efficientdet_lite0/int8/1/efficientdet_lite0.tflite" \
  "https://storage.googleapis.com/mediapipe-models/object_detector/efficientdet_lite0/float32/latest/efficientdet_lite0.tflite" \
  "https://storage.googleapis.com/mediapipe-models/object_detector/efficientdet_lite0/float32/1/efficientdet_lite0.tflite"; do
  if curl -fsSL --retry 3 -o "$MODELO" "$url"; then
    echo "Modelo: $url"
    break
  fi
done
if [ ! -s "$MODELO" ]; then
  echo "::error::No se pudo bajar el modelo del detector."
  exit 1
fi
ls -la "$MODELO"

# Las etiquetas vienen dentro del modelo (metadatos en formato zip).
LISTA=$(unzip -Z1 "$MODELO" 2>/dev/null | grep -m1 -i '\.txt$' || true)
if [ -n "$LISTA" ]; then
  unzip -p "$MODELO" "$LISTA" > assets/models/labels.txt
  echo "Etiquetas ($LISTA): $(wc -l < assets/models/labels.txt) líneas"
  head -n 20 assets/models/labels.txt | tr '\n' '|'; echo
else
  echo "El modelo no trae etiquetas: se usa la lista COCO incluida en la app."
  : > assets/models/labels.txt
fi

# Declarar la carpeta en el pubspec.
if ! grep -q "assets/models/" pubspec.yaml; then
  sed -i 's|^  uses-material-design: true|  uses-material-design: true\n  assets:\n    - assets/models/|' pubspec.yaml
fi
grep -n -A3 "uses-material-design" pubspec.yaml
