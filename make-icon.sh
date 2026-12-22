set -eu
cd "$(dirname "$0")"
dir=work/AppIcon.iconset
mkdir -p "$dir"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        pixels=$((size * scale))
        sips -z "$pixels" "$pixels" AppIcon.png --out "$dir/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
perl -e '
my $data="";
for my $size (16,32,128,256,512) {
 for my $suffix ("","\@2x") {
  my $id=shift;
  open my $f,"<","work/AppIcon.iconset/icon_${size}x${size}${suffix}.png" or die $!;
  local $/;
  my $png=<$f>;
  $data.=$id.pack("N",8+length($png)).$png;
 }
}
print "icns",pack("N",8+length($data)),$data;
' icp4 ic11 icp5 ic12 ic07 ic13 ic08 ic14 ic09 ic10 > AppIcon.icns
