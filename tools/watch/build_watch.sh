#!/bin/zsh
# build_watch.sh <mounted SE 2 17.7 root> <out dir>: the Apple Watch companion stack (PORT_LOG 2026-12-09), staged as a root
# tree in <out>. run.tool's get_se2_files runs it while the SE 2 root image is mounted; the install copies <out> into the
# overlay and adds the dylibs and launchd jobs.
#  1. tools/e2a/e2a_tree.py copies watch_files.txt (2,946 SE 2 paths: Bridge.app from staged_system_apps to /Applications,
#     ~190 daemons/plug-ins/bundles and their resources and signatures), translates every arm64e Mach-O to arm64 (e2a: PAC
#     ops, chained fixups, LSE atomics, FP16 FMOV) and re-signs innermost first with Apple's identifiers and entitlements.
#  2. artifacts/watch_cache_se2_17.7_a10.tar.gz: 38 frameworks/face and complication bundles that exist only in the SE 2's
#     dyld cache, pre-extracted with Tools/cache_xplant.sh (dyldex_fb -> uncache -> e2a -> swift_relfix -> objc_flagfix ->
#     objc_rofix -> seladd_fix -> catimp_fix). Dropped into their bundle folders, then each bundle is signed.
#  3. Paramecium and PrideWeave faces: Metal dispatchThreads needs non-uniform threadgroups (A11+); the selector is renamed
#     to /usr/lib/a10dispatch.dylib's dispatchThreadz:, which dispatches whole threadgroups (tools/a10dispatch).
#  4. NTKFaceSnapshotService (face gallery thumbnails) is a framework XPC service, which launchd won't bootstrap:
#     nanotimekitcompaniond and the service load /usr/lib/xpcmach.dylib (tools/xpcmach) to use a Mach service instead, and
#     nanotimekitcompaniond gets that name in its mach-lookup exception entitlement.
#  5. Bridge.app: SBAppTags watch-companion removed (SpringBoard hides the app on a device without the capability).
#  6. usr/share/launchreg/watch: the 30 job plists (Disabled removed; registered at boot by launchreg).
set -e
here=${0:A:h}
tools=${here:h}
art=${tools:h}/artifacts
mnt=$1 out=$2
[[ -d "$mnt/System" && -n "$out" ]] || { echo "usage: build_watch.sh <SE 2 root> <out>"; exit 2 }
rm -rf "$out"
mkdir -p "$out"
tmp=$(mktemp -d)
trap "rm -rf '$tmp'" EXIT

sign_bundle() {     # <bundle dir> [entitlements]: ad hoc, identifier from Info.plist
	local b=$1 id
	id=$(plutil -extract CFBundleIdentifier raw "$b/Info.plist" 2> /dev/null) || id=com.apple.${${b:t}:r}
	if [[ -n "$2" ]]; then codesign -f -s - -i "$id" --entitlements "$2" --generate-entitlement-der "$b" 2> /dev/null
	else codesign -f -s - -i "$id" "$b" 2> /dev/null; fi
	codesign -v "$b" 2> /dev/null || { echo "codesign of $b failed"; exit 1 }
}
ents_of() { codesign -d --entitlements - --xml "$1" 2> /dev/null > "$2" }

# 1
python3 -I "$tools/e2a/e2a_tree.py" "$mnt" "$here/watch_files.txt" "$out" --map private/var/staged_system_apps/=Applications/ \
	> "$tmp/e2a_tree.log" || { cat "$tmp/e2a_tree.log"; echo 'e2a_tree failed'; exit 1 }
tail -1 "$tmp/e2a_tree.log"

# 2
tar -xzf "$art/watch_cache_se2_17.7_a10.tar.gz" -C "$out"
tar -tzf "$art/watch_cache_se2_17.7_a10.tar.gz" | while IFS= read -r img; do
	[[ -f "$out/$img" ]] || continue
	sign_bundle "$out/${img:h}"
done

# 3
local fb=System/Library/NanoTimeKit/FaceBundles f
for f in NTKParameciumFaceBundleCompanion NTKPrideWeaveFaceBundleCompanion; do
	python3 -I "$tools/a10dispatch/a10dispatch_patch.py" "$out/$fb/$f.bundle/$f" > /dev/null || { echo "a10dispatch patch of $f failed"; exit 1 }
	sign_bundle "$out/$fb/$f.bundle"
done

# 4
local ntk=System/Library/PrivateFrameworks/NanoTimeKit.framework
local svc=$ntk/XPCServices/NTKFaceSnapshotService.xpc
ents_of "$out/$svc" "$tmp/svc.plist"
python3 -I "$tools/locspoof/add_weak_dylib.py" "$out/$svc/NTKFaceSnapshotService" "$out/$svc/NTKFaceSnapshotService" /usr/lib/xpcmach.dylib > /dev/null
sign_bundle "$out/$svc" "$tmp/svc.plist"
ents_of "$out/$ntk/nanotimekitcompaniond" "$tmp/ntkd.plist"
plutil -convert xml1 "$tmp/ntkd.plist"
/usr/libexec/PlistBuddy -c 'Add :com.apple.security.exception.mach-lookup.global-name: string com.apple.NTKFaceSnapshotService' "$tmp/ntkd.plist"
python3 -I "$tools/locspoof/add_weak_dylib.py" "$out/$ntk/nanotimekitcompaniond" "$out/$ntk/nanotimekitcompaniond" /usr/lib/xpcmach.dylib > /dev/null
codesign -f -s - -i com.apple.nanotimekitcompaniond --entitlements "$tmp/ntkd.plist" --generate-entitlement-der "$out/$ntk/nanotimekitcompaniond" 2> /dev/null
codesign -v "$out/$ntk/nanotimekitcompaniond" || { echo 'codesign of nanotimekitcompaniond failed'; exit 1 }

# 5
ents_of "$out/Applications/Bridge.app" "$tmp/bridge.plist"
/usr/libexec/PlistBuddy -c 'Delete :SBAppTags' "$out/Applications/Bridge.app/Info.plist"
sign_bundle "$out/Applications/Bridge.app" "$tmp/bridge.plist"

# 6
mkdir -p "$out/usr/share/launchreg/watch"
cp "$here"/launchd/*.plist "$out/usr/share/launchreg/watch/"
chmod 644 "$out"/usr/share/launchreg/watch/*.plist

touch "$out/.complete"
echo "build_watch: done"
