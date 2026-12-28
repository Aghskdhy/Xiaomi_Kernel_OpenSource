### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=Surya Kernel 4.14.117-perf-g3347dc5db
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=surya
device.name2=karna
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties


### AnyKernel install
## boot files attributes
boot_attributes() {
set_perm_recursive 0 0 755 644 $RAMDISK/*;
set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
} # end attributes

# boot shell variables
BLOCK=auto;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# boot install
dump_boot;
write_boot;
## end boot install

# additional stock-layout partitions: dtbo.img is flashed by write_boot
# (flash_generic dtbo in ak3-core); flash dtb.img the same way when present
if [ -f $AKHOME/dtb.img ]; then
  dtbpart="";
  for path in /dev/block/mapper /dev/block/by-name /dev/block/bootdevice/by-name; do
    for file in dtb dtb$SLOT; do
      if [ -e $path/$file ]; then dtbpart=$path/$file; break 2; fi;
    done;
  done;
  if [ "$dtbpart" ]; then
    ui_print "Flashing dtb.img to $dtbpart...";
    flash_generic dtb;
  else
    ui_print "dtb partition not found, skipping dtb.img";
  fi;
fi;
