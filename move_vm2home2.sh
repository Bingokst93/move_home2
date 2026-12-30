#!/bin/bash
# move_vm_2home2.sh - Chuyen nong disk VM tu /home sang /home2 (live, khong tat may)
# Cach dung: ./move_vm_2home2.sh <UUID_CUA_VM>
# Yeu cau: VM dang chay (live blockcopy), du dung luong o /home2

set -u

UUID="$1"

if [ -z "$UUID" ]; then
    echo "[-] Loi: Thieu UUID cua VM."
    echo "[-] Cach dung: $0 <UUID_CUA_VM>"
    exit 1
fi

OLD_PATH="/home/vf-data/disk/${UUID}_1.img"
NEW_PATH="/home2/vf-data-ext/disk/${UUID}_1.img"
NEW_DIR="$(dirname "$NEW_PATH")"
XML_BACKUP="/tmp/${UUID}.xml"

# Kiem tra file disk goc co ton tai khong
if [ ! -f "$OLD_PATH" ]; then
    echo "[-] Loi: Khong tim thay file disk tai $OLD_PATH"
    exit 1
fi

# Kiem tra file dich da ton tai chua (tranh ghi de)
if [ -e "$NEW_PATH" ]; then
    echo "[-] Loi: File dich da ton tai: $NEW_PATH"
    echo "[-] Hay kiem tra/xoa file nay truoc khi chay lai."
    exit 1
fi

# Kiem tra VM co dang chay khong (blockcopy live yeu cau VM running hoac paused)
# Paused van move duoc, tham chi an toan hon vi disk khong bi ghi trong luc copy.
STATE="$(virsh domstate "$UUID" 2>/dev/null || echo "unknown")"
if [ "$STATE" != "running" ] && [ "$STATE" != "paused" ]; then
    echo "[-] Loi: VM $UUID dang o trang thai '$STATE', khong phai 'running' hay 'paused'."
    echo "[-] Script nay chi lam live blockcopy cho VM dang chay hoac dang pause."
    exit 1
fi

echo "[+] Dang kiem tra thiet bi o cung (Target) cua VM $UUID..."
TARGET=$(virsh domblklist "$UUID" 2>/dev/null | awk -v path="$OLD_PATH" '$2 == path {print $1}')

if [ -z "$TARGET" ]; then
    # Fallback tu dong lay o dia dau tien neu khong khop duong dan tuyet doi
    TARGET=$(virsh domblklist "$UUID" 2>/dev/null | awk 'NR>2 && $1!="" {print $1; exit}')
fi

if [ -z "$TARGET" ]; then
    echo "[-] Loi: Khong xac dinh duoc target block device cho VM $UUID"
    exit 1
fi
echo "[+] Phat hien o dia Target: $TARGET"

# Kiem tra VM la Persistent hay Transient truoc khi undefine
IS_PERSISTENT="$(virsh dominfo "$UUID" 2>/dev/null | awk '/Persistent:/ {print $2}')"
WAS_PERSISTENT="no"
if [ "$IS_PERSISTENT" = "yes" ]; then
    WAS_PERSISTENT="yes"
fi
echo "[+] VM Persistent: $IS_PERSISTENT (se chi undefine/define lai neu la Persistent)"

echo "[+] Buoc 1/6: Backup file XML cau hinh VM..."
virsh dumpxml "$UUID" > "$XML_BACKUP" || {
    echo "[-] Loi: Khong backup duoc XML."
    exit 1
}

echo "[+] Buoc 2/6: Tao thu muc dich tren /home2 (neu chua co)..."
mkdir -p "$NEW_DIR" || {
    echo "[-] Loi: Khong tao duoc thu muc $NEW_DIR"
    exit 1
}
# Dam bao qemu/libvirt co quyen ghi vao thu muc dich
chown libvirt-qemu:libvirt-qemu "$NEW_DIR" 2>/dev/null || true
chmod 755 "$NEW_DIR"

# Kiem tra dung luong trong o /home2 co du khong
OLD_SIZE="$(stat -c%s "$OLD_PATH")"
AVAIL="$(df --output=avail -B1 "$NEW_DIR" | tail -n 1)"
if [ "$AVAIL" -lt "$OLD_SIZE" ]; then
    echo "[-] Loi: /home2 khong du dung luong trong (can $(numfmt --to=iec "$OLD_SIZE"), con $(numfmt --to=iec "$AVAIL"))."
    exit 1
fi

if [ "$WAS_PERSISTENT" = "yes" ]; then
    echo "[+] Buoc 3/6: Chuyen tam VM sang trang thai Transient..."
    virsh undefine "$UUID" --keep-nvram || {
        echo "[-] Loi: Khong undefine duoc VM."
        exit 1
    }
else
    echo "[+] Buoc 3/6: VM von da la Transient, bo qua buoc undefine."
fi

echo "[+] Buoc 4/6: Bat dau Live Blockcopy sang /home2 (Dang dong bo du lieu, vui long cho)..."
if ! virsh blockcopy "$UUID" "$TARGET" "$NEW_PATH" --wait --verbose --pivot; then
    echo "[-] Loi trong qua trinh blockcopy! Dang phuc hoi trang thai cu..."
    if [ "$WAS_PERSISTENT" = "yes" ]; then
        virsh define "$XML_BACKUP"
    fi
    exit 1
fi

if [ "$WAS_PERSISTENT" = "yes" ]; then
    echo "[+] Buoc 5/6: Khoi phuc cau hinh Persistent cho VM..."
    virsh define "$XML_BACKUP" || {
        echo "[-] Loi: Khong define lai duoc VM tu $XML_BACKUP"
        echo "[-] File XML backup van nam o $XML_BACKUP, hay define tay: virsh define $XML_BACKUP"
        exit 1
    }
else
    echo "[+] Buoc 5/6: VM von la Transient, khong can define lai."
fi

echo "[+] Buoc 6/6: Don dep file cu va tao Symlink sang /home2..."
rm -f "$OLD_PATH"
ln -s "$NEW_PATH" "$OLD_PATH"
chown -h libvirt-qemu:libvirt-qemu "$OLD_PATH"

echo "[+] Kiem tra lai:"
virsh domblklist "$UUID"
ls -lh "$NEW_PATH" "$OLD_PATH"

echo "[+] HOAN TAT! VM $UUID da duoc chuyen nong sang /home2 thanh cong!"
echo "[+] File XML backup: $XML_BACKUP"

