#!/usr/bin/env bash
# Baja el detector de personas y animales (EfficientDet-Lite0, COCO) a
# assets/models/ y lo agrega al pubspec. Se corre dentro de la carpeta app/.
set -euo pipefail

mkdir -p assets/models
MODELO=assets/models/detector.tflite
# Modelo con el paso final incluido (entrega cajas, clases, puntajes y cantidad).
# Lite2 (448 px) reconoce bastante mejor que Lite0; Lite0 queda de respaldo.
for url in \
  "https://storage.googleapis.com/download.tensorflow.org/models/tflite/task_library/object_detection/android/lite-model_efficientdet_lite2_detection_metadata_1.tflite" \
  "https://tfhub.dev/tensorflow/lite-model/efficientdet/lite2/detection/metadata/1?lite-format=tflite" \
  "https://storage.googleapis.com/download.tensorflow.org/models/tflite/task_library/object_detection/android/lite-model_efficientdet_lite0_detection_metadata_1.tflite" \
  "https://tfhub.dev/tensorflow/lite-model/efficientdet/lite0/detection/metadata/1?lite-format=tflite"; do
  if curl -fsSL --retry 3 -o "$MODELO" "$url" && [ "$(stat -c %s "$MODELO")" -gt 1000000 ]; then
    echo "Modelo: $url"
    break
  fi
  rm -f "$MODELO"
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
