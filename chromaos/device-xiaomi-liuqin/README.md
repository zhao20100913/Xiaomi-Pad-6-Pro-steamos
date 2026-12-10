# device-xiaomi-liuqin

Device enablement package for **Xiaomi liuqin (`liuqin` / `sm8475`)** under [Project ChromaOS](https://github.com/Project-ChromaOS/ChromaOS).

## Build

```bash
python3 tools/validate-device.py --device ../device-xiaomi-liuqin --strict-files
sudo python3 tools/chroma-build.py \
  --vmware /path/to/chromiumos.vmdk \
  --device ../device-xiaomi-liuqin \
  --mode loopback --size-gb 20 --gzip \
  --out ./dist/xiaomi-liuqin
```
