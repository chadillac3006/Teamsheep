#!/bin/bash
# A real TeamSpeak 6 server of our own on a Mac that has none: in a small Linux machine run by QEMU (GitHub's Macs can't run
# Docker). Nothing on it is anyone's: made for one test run and thrown away with it.
#
#   scripts/test-server.sh start <folder>   until it answers; the admin's key is then in <folder>/key
#   scripts/test-server.sh stop <folder>
#
# It listens on this Mac's 9987 (voice) and 30033 (files). By starting it the licence of the free server is accepted.
set -e
WHAT=$1; D=$2; mkdir -p "$D"; cd "$D"
case "$WHAT" in
stop) kill "$(cat pid)" 2>/dev/null || true; exit 0;;
esac
# A download that is cut off goes on where it was
get() {
  for i in $(seq 1 12); do
    curl -fsSL --connect-timeout 20 --speed-time 20 --speed-limit 20000 -C - -o "$1.part" "$2" && { mv "$1.part" "$1"; return 0; }
    echo "the download of $1 was cut off ($i)"; sleep 3
  done
  return 1
}
REPO=https://api.github.com/repos/teamspeak/teamspeak6-server/releases
AUTH=(); [ -z "$GH_TOKEN" ] || AUTH=(-H "Authorization: Bearer $GH_TOKEN")
for i in 1 2 3 4 5; do curl -fsSL "${AUTH[@]}" "$REPO?per_page=1" > release.json && break; sleep 5; done
python3 - <<'PY'
import json
r = json.load(open("release.json"))[0]
print("TeamSpeak server", r["tag_name"], [a["name"] for a in r["assets"]])
def pick(*words): return next((a["browser_download_url"] for a in r["assets"] if all(w in a["name"].lower() for w in words) and "tar" in a["name"]), None)
arm = pick("linux", "arm64") or pick("linux", "aarch64")
open("arch", "w").write("arm64" if arm else "amd64")
open("url", "w").write(arm or pick("linux", "amd64") or pick("linux", "x86_64") or pick("linux"))
PY
ARCH=$(cat arch); echo "for $ARCH"
[ -f server.tar ] || get server.tar "$(cat url)"
[ -f linux.qcow2 ] || get linux.qcow2 "https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-$ARCH.qcow2"
cp linux.qcow2 disk.qcow2
# The server needs this library, which the small Linux doesn't have
POOL=https://deb.debian.org/debian/pool/main/g/gcc-12
DEB=$(curl -fsSL --retry 5 --retry-all-errors "$POOL/" | grep -oE "libatomic1_[^\"<>]*_$ARCH\.deb" | sort -u | tail -1); [ -f libatomic.deb ] || get libatomic.deb "$POOL/$DEB"
rm -rf seed seed.iso; mkdir seed; cp server.tar seed/server.tar; cp libatomic.deb seed/
echo "instance-id: ts" > seed/meta-data
# Two ways in, as from two networks: people who come by 9988 have another address than those who come by 9987
printf 'version: 2\nethernets:\n  all:\n    match: {name: "e*"}\n    dhcp4: true\n    dhcp4-overrides: {use-routes: true}\n' > seed/network-config
cat > seed/user-data <<'YAML'
#cloud-config
password: test
chpasswd: { expire: false }
ssh_pwauth: true
package_update: false
write_files:
  - path: /root/run.sh
    permissions: '0755'
    content: |
      #!/bin/bash
      mkdir -p /mnt/seed /opt/ts; mount -o ro -L cidata /mnt/seed 2>/dev/null || mount -o ro /dev/vdb /mnt/seed || mount -o ro /dev/sr0 /mnt/seed
      tar xf /mnt/seed/server.tar -C /opt/ts; dpkg -i /mnt/seed/libatomic.deb
      B=$(find /opt/ts -type f \( -name tsserver -o -name ts6server -o -name 'ts3server' \) | head -1)
      echo "SERVER STARTING $B" > /dev/console
      chmod +x "$B"; useradd -m ts 2>/dev/null; chown -R ts /opt/ts
      su ts -c "cd $(dirname "$B") && LD_LIBRARY_PATH=. $B --accept-license" > /var/log/ts.log 2>&1 &
      sleep 1; tail -n +1 -F /var/log/ts.log > /dev/console 2>/dev/null &
      sleep 25; tail -q -n +1 -F $(find /opt/ts -name '*.log' -path '*logs*') > /dev/console 2>/dev/null
runcmd:
  - [ bash, -c, "nohup /root/run.sh >/dev/null 2>&1 &" ]
YAML
hdiutil makehybrid -quiet -o seed.iso -iso -joliet -default-volume-name cidata seed
Q=$(brew --prefix)/share/qemu
if [ "$ARCH" = arm64 ]; then
  cp "$Q/edk2-aarch64-code.fd" code.fd; dd if=/dev/zero of=vars.fd bs=1m count=64 2>/dev/null
  M=(qemu-system-aarch64 -M virt,gic-version=3 -cpu cortex-a72 -drive if=pflash,format=raw,readonly=on,file=code.fd -drive if=pflash,format=raw,file=vars.fd)
else
  M=(qemu-system-x86_64 -M q35 -cpu max)
fi
rm -f serial.log
nohup "${M[@]}" -accel tcg,thread=multi -smp 2 -m 1024 -display none -serial file:serial.log -monitor none \
  -drive if=virtio,format=qcow2,file=disk.qcow2 -drive if=virtio,format=raw,readonly=on,file=seed.iso \
  -netdev user,id=n,hostfwd=udp:127.0.0.1:9987-:9987,hostfwd=tcp:127.0.0.1:30033-:30033 -device virtio-net-pci,netdev=n \
  -netdev user,id=m,net=10.0.3.0/24,hostfwd=udp:127.0.0.1:9988-:9987 -device virtio-net-pci,netdev=m > qemu.log 2>&1 &
echo $! > pid; sudo -n renice -n -15 -p $! > /dev/null 2>&1 || true     # it must not starve beside the simulator
for i in $(seq 1 120); do
  sleep 5
  KEY=$(grep -aoE 'token=[A-Za-z0-9+/=]{20,}' serial.log 2>/dev/null | head -1 | cut -d= -f2-)
  [ -z "$KEY" ] || { echo "$KEY" > key; echo "server up after $((i * 5)) s"; exit 0; }
  kill -0 "$(cat pid)" 2>/dev/null || { echo "the machine stopped"; cat qemu.log; exit 1; }
done
echo "no key"; tail -60 serial.log; exit 1
