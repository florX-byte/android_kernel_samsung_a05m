#!/sbin/sh
zip_has_entry() {
    unzip -l "$ZIPFILE" 2>/dev/null | awk '{print $4}' | grep -Fxq "$1"
}

package_install_img() {
    ui_print "- Flashing partition $(echo "$2" | cut -d '/' -f 5)"
    unzip -p "$ZIPFILE" "$1" > "$2"
}

patch_lkm_partitions() {
    has_sys=0
    has_vndr=0
    has_vboot=0
    zip_has_entry "new_system_dlkm.img" && has_sys=1
    zip_has_entry "new_vendor_dlkm.img" && has_vndr=1
    zip_has_entry "new_vendor_boot.img" && has_vboot=1

    if [ "$has_sys" -eq 0 ] && [ "$has_vndr" -eq 0 ] && [ "$has_vboot" -eq 0 ]; then
        ui_print "- No LKM partition images found in zip, skipping LKM partition patch."
        return 0
    fi

    if [ "$has_sys" -eq 1 ] && [ "$has_vndr" -eq 1 ]; then
        sys_dlkm=$(unzip -p "$ZIPFILE" "new_system_dlkm.img" | wc -c)
        vndr_dlkm=$(unzip -p "$ZIPFILE" "new_vendor_dlkm.img" | wc -c)
        if [ "$sys_dlkm" -gt 0 ] && [ "$vndr_dlkm" -gt 0 ]; then
            ui_print "- Unmapping and removing system_dlkm / vendor_dlkm"
            lptools_static unmap system_dlkm && lptools_static remove system_dlkm
            lptools_static unmap vendor_dlkm && lptools_static remove vendor_dlkm
            ui_print "- Creating system_dlkm ($sys_dlkm) & vendor_dlkm ($vndr_dlkm)"
            if ! lptools_static create vendor_dlkm "$vndr_dlkm" || \
               ! lptools_static create system_dlkm "$sys_dlkm"; then
                ui_print "! Error: failed to create dynamic LKM partitions."
                return 1
            fi
            ui_print "- Remapping"
            if ! lptools_static map vendor_dlkm || \
               ! lptools_static map system_dlkm; then
                ui_print "! Error: failed to map dynamic LKM partitions."
                return 1
            fi
            package_install_img "new_system_dlkm.img" "/dev/block/mapper/system_dlkm"
            package_install_img "new_vendor_dlkm.img" "/dev/block/mapper/vendor_dlkm"
            ui_print "- Unmapping and remapping"
            lptools_static unmap system_dlkm
            lptools_static unmap vendor_dlkm
            lptools_static map vendor_dlkm
            lptools_static map system_dlkm
        else
            ui_print "! Warning: empty DLKM image detected, skipping system_dlkm/vendor_dlkm."
        fi
    elif [ "$has_sys" -eq 1 ] || [ "$has_vndr" -eq 1 ]; then
        ui_print "! Warning: incomplete DLKM pair (need both system_dlkm and vendor_dlkm), skipping."
    fi

    if [ "$has_vboot" -eq 1 ]; then
        vboot_size=$(unzip -p "$ZIPFILE" "new_vendor_boot.img" | wc -c)
        if [ "$vboot_size" -gt 0 ]; then
            package_install_img "new_vendor_boot.img" "/dev/block/by-name/vendor_boot"
        else
            ui_print "! Warning: new_vendor_boot.img is empty, skipping."
        fi
    fi

    ui_print "- Done"
}