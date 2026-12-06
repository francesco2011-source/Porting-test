. "$(dirname "$0")/_common.sh"
# The LunarG Vulkan SDK: the loader in /usr/local/lib and the static SPIRV-Tools the driver build links.
[ -f /usr/local/lib/libvulkan.1.dylib ] && { echo "Vulkan SDK già installato"; exit 0; }
T=$(mktemp -d); cd "$T"
echo "Scarico il Vulkan SDK da LunarG…"
if curl -fL https://sdk.lunarg.com/sdk/download/latest/mac/vulkan_sdk.zip -o sdk.zip; then
  ditto -x -k sdk.zip .
else
  curl -fL https://sdk.lunarg.com/sdk/download/latest/mac/vulkan_sdk.dmg -o sdk.dmg
  hdiutil attach -nobrowse -mountpoint "$T/mnt" sdk.dmg >/dev/null
fi
APP=$(find "$T" -maxdepth 3 -name '*.app' | head -1)
[ -n "$APP" ] || { echo "Installer non trovato nel pacchetto"; exit 1; }
EXE="$APP/Contents/MacOS/$(/usr/bin/defaults read "$APP/Contents/Info" CFBundleExecutable)"
echo "Installo con $EXE"
as_root "$EXE" --root "$HOME/VulkanSDK" --accept-licenses --default-answer --confirm-command install com.lunarg.vulkan.core com.lunarg.vulkan.usr
[ -f /usr/local/lib/libvulkan.1.dylib ] || { echo "Il loader Vulkan non è in /usr/local/lib"; exit 1; }
