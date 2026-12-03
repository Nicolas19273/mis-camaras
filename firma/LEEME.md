# Firma de la app

Android solo instala una versión nueva **encima** de la anterior si las dos
están firmadas con la misma clave. Esta carpeta guarda esa clave, **cifrada**:

- `debug.keystore.enc` — la clave de firma cifrada con AES-256. Sin el secreto
  `FIRMA_CLAVE` no sirve de nada, así que puede estar en un repositorio público.
- La crea sola GitHub Actions (`compilar-apk.yml`) la primera vez que existe el
  secreto `FIRMA_CLAVE`, a partir de la firma que ya se usaba.

**Importante:** guarda `FIRMA_CLAVE` en un lugar seguro (por ejemplo, un gestor
de contraseñas). Con este archivo + esa clave se recupera la firma aunque GitHub
borre todo lo demás. Si se pierden las dos, las próximas versiones no se podrán
instalar encima de las anteriores.

Además, antes de publicar cada versión, GitHub comprueba que la firma del APK
nuevo sea idéntica a la de la última versión publicada; si no, no la publica.
