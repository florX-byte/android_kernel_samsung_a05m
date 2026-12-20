#!/sbin/sh
package_install_img() {
    ui_print "- Flashing partition $(echo $2 | cut -d '/' -f 5)"
    unzip -p "$ZIPFILE" $1 >$2
}

patch_lkm_partitions() {
	# Static variable
	sys_dlkm=34188544  # raw img size of system_dlkm in bytes
	vndr_dlkm=34188544 # raw img size of system_dlkm in bytes
	# Unmap
	ui_print "- Unmapping and removing "	
	lptools_static unmap system_dlkm && lptools_static remove system_dlkm
	lptools_static unmap vendor_dlkm && lptools_static remove vendor_dlkm
	# Create
	ui_print "- Creating "	
	lptools_static create vendor_dlkm $vndr_dlkm
	lptools_static create system_dlkm $sys_dlkm
	# Remap
	ui_print "- Remapping "
	lptools_static map vendor_dlkm
	lptools_static map system_dlkm
	# Install dynamic img
	package_install_img "new_system_dlkm.img" "/dev/block/mapper/system_dlkm"
	package_install_img "new_vendor_dlkm.img" "/dev/block/mapper/vendor_dlkm"		
	# Unmap
	ui_print "- Unmapping and Remapping "
	lptools_static unmap system_dlkm
	lptools_static unmap vendor_dlkm
	# Remap	
	lptools_static map vendor_dlkm
	lptools_static map system_dlkm
	# Install static img
	package_install_img "new_vendor_boot.img" "/dev/block/by-name/vendor_boot"
	ui_print "- Done "

}