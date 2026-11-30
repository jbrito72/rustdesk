# hbbs con respuestas UDP rellenadas

## Problema
Algunas redes (en la de Jorge, router o proveedor de internet) descartan los datagramas UDP con carga
útil de **2 bytes**. Cuando un equipo ya registrado vuelve a registrarse desde la misma IP, `hbbs` le
contesta `RegisterPeerResponse{request_pk:false}`, que mide exactamente 2 bytes (`3a 00`). Esa respuesta
no llega, el cliente la da por perdida, muestra "No está listo", y recrea su socket UDP cada ~60 s.
(Los de 3 bytes y más sí llegan: `RegisterPkResponse OK` = 3 bytes, `request_pk:true` = 4 bytes.)
En esa red el servidor veía al equipo en línea, pero el cliente nunca lo daba por registrado.

## Arreglo
`patches/0001-pad-short-udp-replies.patch` añade a las respuestas UDP cortas (`RegisterPeerResponse` y
`RegisterPkResponse`) un campo protobuf desconocido (nº 15, 8 bytes a cero). Todo cliente protobuf ignora
los campos desconocidos y el datagrama pasa a medir 12-14 bytes. Medido contra la imagen oficial:

| respuesta | oficial | parcheado |
|---|---|---|
| RegisterPeer, equipo ya registrado | 2 B | 12 B |
| RegisterPk | 3 B | 13 B |
| RegisterPeer, ID desconocido | 4 B | 14 B |

## Construir y desplegar
```sh
deploy/hbbs-padded/build.sh                 # -> rd-hbbs:1.1.16-pad (linux/amd64, ~6 min)
docker save rd-hbbs:1.1.16-pad | gzip | ssh <servidor> 'sudo docker load'
```
En el compose del servidor, solo el servicio `hbbs` cambia de imagen (`hbbr` sigue siendo el oficial):
```yaml
  hbbs:
    image: rd-hbbs:1.1.16-pad
    command: hbbs
```
Las llaves y la base viven en `./data` y no cambian. Reversión: volver a `rustdesk/rustdesk-server:1.1.16`
y `docker compose up -d hbbs`.

## Mantenimiento
Al subir de versión de `rustdesk-server`: cambiar `TAG`, `COMMIT` y `HBB_COMMON` en `build.sh`, comprobar que
el parche aplica (`git apply --check`) y volver a medir los tamaños. Si el parche ya no aplica, hay que
recolocarlo en `update_addr` y en los dos sitios donde se construye `RegisterPkResponse` por UDP.
