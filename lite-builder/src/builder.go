package main

import (
	"archive/zip"
	"bufio"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
)

type EnvStatus struct {
	OS          string `json:"os"`
	Arch        string `json:"arch"`
	ShareDir    string `json:"share_dir"`
	HasJava     bool   `json:"has_java"`
	HasAndroid  bool   `json:"has_android_sdk"`
	AndroidSDK  string `json:"android_sdk"`
	HasClangNDK bool   `json:"has_ndk"`
	CanAndroid  bool   `json:"can_android"`
	CanIOSProj  bool   `json:"can_ios_bundle"`
	PrereqNote  string `json:"prereq_note"`
}

func findShareDir() string {
	exe, _ := os.Executable()
	var candidates []string
	if exe != "" {
		d := filepath.Dir(exe)
		candidates = append(candidates,
			filepath.Join(d, "share"),
			filepath.Join(d, "..", "share"),
		)
	}
	cwd, _ := os.Getwd()
	if cwd != "" {
		candidates = append(candidates,
			filepath.Join(cwd, "share"),
			filepath.Join(cwd, "..", "share"),
			filepath.Join(cwd, "..", "..", "share"),
		)
	}
	for _, c := range candidates {
		abs, err := filepath.Abs(c)
		if err != nil {
			continue
		}
		if _, err := os.Stat(filepath.Join(abs, "android", "AndroidManifest.xml")); err == nil {
			return abs
		}
	}
	return ""
}

func pickHighestDir(parent, prefer string) string {
	if prefer != "" {
		p := filepath.Join(parent, prefer)
		if st, err := os.Stat(p); err == nil && st.IsDir() {
			return p
		}
	}
	entries, err := os.ReadDir(parent)
	if err != nil {
		return ""
	}
	var names []string
	for _, e := range entries {
		if e.IsDir() && !strings.HasPrefix(e.Name(), ".") {
			names = append(names, e.Name())
		}
	}
	if len(names) == 0 {
		return ""
	}
	sort.Strings(names)
	return filepath.Join(parent, names[len(names)-1])
}

type androidTools struct {
	SDK        string
	BuildTools string
	AndroidJar string
	NDK        string
	CC         string
	Aapt2      string
	D8         string
	Zipalign   string
	Apksigner  string
}

func resolveTool(dir, base string, winExts ...string) string {
	if runtime.GOOS == "windows" {
		for _, ext := range winExts {
			p := filepath.Join(dir, base+ext)
			if _, err := os.Stat(p); err == nil {
				return p
			}
		}
	}
	return filepath.Join(dir, base)
}

func detectAndroidTools() (androidTools, bool) {
	home, _ := os.UserHomeDir()
	cands := []string{
		os.Getenv("ANDROID_HOME"),
		os.Getenv("ANDROID_SDK_ROOT"),
		filepath.Join(home, "Library", "Android", "sdk"),
		filepath.Join(home, "Android", "Sdk"),
		filepath.Join(os.Getenv("LOCALAPPDATA"), "Android", "Sdk"),
	}
	var sdk string
	for _, c := range cands {
		if c == "" {
			continue
		}
		if st, err := os.Stat(c); err == nil && st.IsDir() {
			sdk = c
			break
		}
	}
	if sdk == "" {
		return androidTools{}, false
	}
	bt := pickHighestDir(filepath.Join(sdk, "build-tools"), "34.0.0")
	plat := pickHighestDir(filepath.Join(sdk, "platforms"), "android-34")
	ndk := pickHighestDir(filepath.Join(sdk, "ndk"), "")
	if bt == "" || plat == "" || ndk == "" {
		return androidTools{}, false
	}
	androidJar := filepath.Join(plat, "android.jar")
	if _, err := os.Stat(androidJar); err != nil {
		return androidTools{}, false
	}
	hostTag := "linux-x86_64"
	switch runtime.GOOS {
	case "darwin":
		hostTag = "darwin-x86_64"
	case "windows":
		hostTag = "windows-x86_64"
	}
	prebuiltDir := pickHighestDir(filepath.Join(ndk, "toolchains", "llvm", "prebuilt"), hostTag)
	if prebuiltDir == "" {
		return androidTools{}, false
	}
	cc := resolveTool(filepath.Join(prebuiltDir, "bin"), "aarch64-linux-android26-clang", ".cmd", ".exe")
	if _, err := os.Stat(cc); err != nil {
		return androidTools{}, false
	}
	return androidTools{
		SDK:        sdk,
		BuildTools: bt,
		AndroidJar: androidJar,
		NDK:        ndk,
		CC:         cc,
		Aapt2:      resolveTool(bt, "aapt2", ".exe"),
		D8:         resolveTool(bt, "d8", ".bat", ".exe"),
		Zipalign:   resolveTool(bt, "zipalign", ".exe"),
		Apksigner:  resolveTool(bt, "apksigner", ".bat", ".exe"),
	}, true
}

func CheckEnv() EnvStatus {
	shareDir := findShareDir()
	_, errJavac := exec.LookPath("javac")
	_, errKeytool := exec.LookPath("keytool")
	hasJava := errJavac == nil && errKeytool == nil

	tools, okTools := detectAndroidTools()
	canIOS := shareDir != ""
	if shareDir != "" {
		if _, err := os.Stat(filepath.Join(shareDir, "ios")); err != nil {
			canIOS = false
		}
	}
	canAndroid := shareDir != "" && hasJava && okTools
	var notes []string
	if shareDir == "" {
		notes = append(notes, "Run from the IgnitionDread folder so share/ is beside the builder.")
	}
	if !hasJava {
		notes = append(notes, "Install JDK 17+ (javac and keytool on PATH) for Android APK builds.")
	}
	if !okTools {
		notes = append(notes, "Install Android SDK build-tools, platform, and NDK (set ANDROID_HOME) for Android APK builds.")
	}
	note := "All prerequisites detected."
	if len(notes) > 0 {
		note = strings.Join(notes, " ")
	}
	return EnvStatus{
		OS:          runtime.GOOS,
		Arch:        runtime.GOARCH,
		ShareDir:    shareDir,
		HasJava:     hasJava,
		HasAndroid:  okTools,
		AndroidSDK:  tools.SDK,
		HasClangNDK: okTools,
		CanAndroid:  canAndroid,
		CanIOSProj:  canIOS,
		PrereqNote:  note,
	}
}

func runTool(dir, exe string, args []string, logFn func(string)) error {
	var cmd *exec.Cmd
	lower := strings.ToLower(exe)
	if runtime.GOOS == "windows" && (strings.HasSuffix(lower, ".bat") || strings.HasSuffix(lower, ".cmd")) {
		cmd = exec.Command("cmd", append([]string{"/c", exe}, args...)...)
	} else {
		cmd = exec.Command(exe, args...)
	}
	cmd.Dir = dir
	pr, pw := io.Pipe()
	cmd.Stdout = pw
	cmd.Stderr = pw
	if err := cmd.Start(); err != nil {
		return err
	}
	go func() {
		defer pr.Close()
		sc := bufio.NewScanner(pr)
		for sc.Scan() {
			logFn(sc.Text())
		}
	}()
	err := cmd.Wait()
	_ = pw.Close()
	return err
}

func collectFilesWithExt(root, ext string) ([]string, error) {
	var out []string
	err := filepath.Walk(root, func(p string, info os.FileInfo, err error) error {
		if err != nil {
			return err
		}
		if !info.IsDir() && strings.HasSuffix(strings.ToLower(info.Name()), ext) {
			out = append(out, p)
		}
		return nil
	})
	return out, err
}

func mergeAPK(baseAPK, dstAPK string, extras map[string]string) error {
	r, err := zip.OpenReader(baseAPK)
	if err != nil {
		return err
	}
	defer r.Close()

	outFile, err := os.Create(dstAPK)
	if err != nil {
		return err
	}
	defer outFile.Close()

	zw := zip.NewWriter(outFile)
	for _, f := range r.File {
		if _, replaced := extras[f.Name]; replaced {
			continue
		}
		rc, err := f.Open()
		if err != nil {
			return err
		}
		hdr := f.FileHeader
		w, err := zw.CreateHeader(&hdr)
		if err != nil {
			_ = rc.Close()
			return err
		}
		if _, err := io.Copy(w, rc); err != nil {
			_ = rc.Close()
			return err
		}
		_ = rc.Close()
	}

	for name, srcPath := range extras {
		src, err := os.Open(srcPath)
		if err != nil {
			return err
		}
		w, err := zw.CreateHeader(&zip.FileHeader{
			Name:   name,
			Method: zip.Deflate,
		})
		if err != nil {
			_ = src.Close()
			return err
		}
		if _, err := io.Copy(w, src); err != nil {
			_ = src.Close()
			return err
		}
		_ = src.Close()
	}
	return zw.Close()
}

func BuildAndroidLite(nupPath, outDir string, logFn func(string)) (string, error) {
	if _, err := ValidateNUP(nupPath); err != nil {
		return "", fmt.Errorf("valid .nup required: %w", err)
	}
	env := CheckEnv()
	if env.ShareDir == "" {
		return "", fmt.Errorf("share/ directory not found")
	}
	if !env.CanAndroid {
		return "", fmt.Errorf("missing Android build tools: %s", env.PrereqNote)
	}
	tools, ok := detectAndroidTools()
	if !ok {
		return "", fmt.Errorf("Android SDK/NDK not found")
	}
	if outDir == "" {
		outDir = filepath.Join(filepath.Dir(env.ShareDir), "out")
	}
	if err := os.MkdirAll(outDir, 0755); err != nil {
		return "", err
	}

	androidDir := filepath.Join(env.ShareDir, "android")
	workDir, err := os.MkdirTemp("", "ignitiondread-apk-*")
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(workDir)

	genDir := filepath.Join(workDir, "gen")
	clsDir := filepath.Join(workDir, "classes")
	dexDir := filepath.Join(workDir, "dex")
	jniWork := filepath.Join(workDir, "jni")
	for _, d := range []string{genDir, clsDir, dexDir, filepath.Join(jniWork, "host"), filepath.Join(jniWork, "third_party", "monocypher"), filepath.Join(jniWork, "third_party", "dht")} {
		if err := os.MkdirAll(d, 0755); err != nil {
			return "", err
		}
	}

	resZip := filepath.Join(workDir, "res.zip")
	baseAPK := filepath.Join(workDir, "base.apk")
	unsignedAPK := filepath.Join(workDir, "unsigned.apk")
	alignedAPK := filepath.Join(workDir, "aligned.apk")
	soPath := filepath.Join(workDir, "libsharelink.so")

	logFn("Compiling Android resources (aapt2)...")
	if err := runTool(androidDir, tools.Aapt2, []string{"compile", "--dir", "res", "-o", resZip}, logFn); err != nil {
		return "", fmt.Errorf("aapt2 compile failed: %w", err)
	}
	if err := runTool(androidDir, tools.Aapt2, []string{
		"link", "-I", tools.AndroidJar, "--manifest", "AndroidManifest.xml",
		"-o", baseAPK, resZip, "--java", genDir, "--min-sdk-version", "26", "--target-sdk-version", "34",
	}, logFn); err != nil {
		return "", fmt.Errorf("aapt2 link failed: %w", err)
	}

	logFn("Compiling Java sources (javac)...")
	srcJava, err := collectFilesWithExt(filepath.Join(androidDir, "src"), ".java")
	if err != nil {
		return "", err
	}
	genJava, err := collectFilesWithExt(genDir, ".java")
	if err != nil {
		return "", err
	}
	javacArgs := append([]string{"-nowarn", "-Xlint:-options", "--release", "8", "-classpath", tools.AndroidJar, "-d", clsDir}, append(srcJava, genJava...)...)
	if err := runTool(androidDir, "javac", javacArgs, logFn); err != nil {
		return "", fmt.Errorf("javac failed: %w", err)
	}

	logFn("Converting bytecode to DEX (d8)...")
	clsFiles, err := collectFilesWithExt(clsDir, ".class")
	if err != nil {
		return "", err
	}
	d8Args := append([]string{"--release", "--min-api", "26", "--lib", tools.AndroidJar, "--output", dexDir}, clsFiles...)
	if err := runTool(androidDir, tools.D8, d8Args, logFn); err != nil {
		return "", fmt.Errorf("d8 failed: %w", err)
	}

	logFn("Compiling native link library (libsharelink.so)...")
	depsDir := filepath.Join(androidDir, "jni", "deps")
	for _, pair := range [][2]string{
		{filepath.Join(androidDir, "jni", "hle.h"), filepath.Join(jniWork, "host", "hle.h")},
		{filepath.Join(androidDir, "jni", "link_jni.c"), filepath.Join(jniWork, "host", "link_jni.c")},
		{filepath.Join(depsDir, "host", "hle_net.h"), filepath.Join(jniWork, "host", "hle_net.h")},
		{filepath.Join(depsDir, "host", "ldn_link.c"), filepath.Join(jniWork, "host", "ldn_link.c")},
		{filepath.Join(depsDir, "host", "ldn_rendezvous.c"), filepath.Join(jniWork, "host", "ldn_rendezvous.c")},
		{filepath.Join(depsDir, "host", "hle_sharelink.c"), filepath.Join(jniWork, "host", "hle_sharelink.c")},
		{filepath.Join(depsDir, "third_party", "monocypher", "monocypher.c"), filepath.Join(jniWork, "third_party", "monocypher", "monocypher.c")},
		{filepath.Join(depsDir, "third_party", "monocypher", "monocypher.h"), filepath.Join(jniWork, "third_party", "monocypher", "monocypher.h")},
		{filepath.Join(depsDir, "third_party", "dht", "dht.c"), filepath.Join(jniWork, "third_party", "dht", "dht.c")},
		{filepath.Join(depsDir, "third_party", "dht", "dht.h"), filepath.Join(jniWork, "third_party", "dht", "dht.h")},
	} {
		if err := copyFile(pair[0], pair[1]); err != nil {
			return "", fmt.Errorf("missing JNI source %s: %w", pair[0], err)
		}
	}
	ccArgs := []string{
		"-shared", "-fPIC", "-O2", "-Wall", "-Wno-unused-function", "-o", soPath,
		filepath.Join(jniWork, "host", "link_jni.c"),
		filepath.Join(jniWork, "host", "ldn_link.c"),
		filepath.Join(jniWork, "host", "ldn_rendezvous.c"),
		filepath.Join(jniWork, "host", "hle_sharelink.c"),
		filepath.Join(jniWork, "third_party", "monocypher", "monocypher.c"),
		filepath.Join(jniWork, "third_party", "dht", "dht.c"),
		"-llog",
	}
	if err := runTool(androidDir, tools.CC, ccArgs, logFn); err != nil {
		return "", fmt.Errorf("NDK clang failed: %w", err)
	}

	logFn("Packaging and signing OrbitalsExoLink.apk...")
	if err := mergeAPK(baseAPK, unsignedAPK, map[string]string{
		"classes.dex":                   filepath.Join(dexDir, "classes.dex"),
		"lib/arm64-v8a/libsharelink.so": soPath,
	}); err != nil {
		return "", fmt.Errorf("APK packaging failed: %w", err)
	}
	if err := runTool(androidDir, tools.Zipalign, []string{"-f", "4", unsignedAPK, alignedAPK}, logFn); err != nil {
		return "", fmt.Errorf("zipalign failed: %w", err)
	}

	home, _ := os.UserHomeDir()
	ks := filepath.Join(home, ".android", "debug.keystore")
	if _, err := os.Stat(ks); os.IsNotExist(err) {
		_ = os.MkdirAll(filepath.Dir(ks), 0755)
		if err := runTool(androidDir, "keytool", []string{
			"-genkeypair", "-keystore", ks, "-storepass", "android", "-keypass", "android",
			"-alias", "androiddebugkey", "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000",
			"-dname", "CN=Android Debug,O=Android,C=US",
		}, logFn); err != nil {
			return "", fmt.Errorf("keytool failed: %w", err)
		}
	}
	dstAPK := filepath.Join(outDir, "OrbitalsExoLink.apk")
	if err := runTool(androidDir, tools.Apksigner, []string{
		"sign", "--ks", ks, "--ks-pass", "pass:android", "--key-pass", "pass:android", "--out", dstAPK, alignedAPK,
	}, logFn); err != nil {
		return "", fmt.Errorf("apksigner sign failed: %w", err)
	}
	if err := runTool(androidDir, tools.Apksigner, []string{"verify", dstAPK}, logFn); err != nil {
		return "", fmt.Errorf("apksigner verify failed: %w", err)
	}
	logFn("Built ExoLink app for Android: " + dstAPK)
	return dstAPK, nil
}

func PackageIOSLiteBundle(nupPath, outDir string, logFn func(string)) (string, error) {
	if _, err := ValidateNUP(nupPath); err != nil {
		return "", fmt.Errorf("valid .nup required: %w", err)
	}
	env := CheckEnv()
	if !env.CanIOSProj {
		return "", fmt.Errorf("share/ios directory not found")
	}
	if outDir == "" {
		outDir = filepath.Join(filepath.Dir(env.ShareDir), "out")
	}
	if err := os.MkdirAll(outDir, 0755); err != nil {
		return "", err
	}
	dstZip := filepath.Join(outDir, "IgnitionDread-iOS-ExoLink-Project.zip")
	f, err := os.Create(dstZip)
	if err != nil {
		return "", err
	}
	defer f.Close()
	zw := zip.NewWriter(f)
	iosRoot := filepath.Join(env.ShareDir, "ios")
	err = filepath.Walk(iosRoot, func(path string, info os.FileInfo, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		if info.IsDir() {
			name := info.Name()
			if name == "build" || name == "build-signed" || strings.HasSuffix(name, ".xcodeproj") {
				return filepath.SkipDir
			}
			return nil
		}
		if info.Name() == ".DS_Store" {
			return nil
		}
		rel, _ := filepath.Rel(env.ShareDir, path)
		rel = filepath.ToSlash(rel)
		w, err := zw.Create(rel)
		if err != nil {
			return err
		}
		src, err := os.Open(path)
		if err != nil {
			return err
		}
		defer src.Close()
		_, err = io.Copy(w, src)
		return err
	})
	if err != nil {
		return "", err
	}
	if err := zw.Close(); err != nil {
		return "", err
	}
	logFn("Packaged iOS ExoLink XcodeGen bundle (sign on a Mac with Xcode): " + dstZip)
	return dstZip, nil
}

func copyFile(src, dst string) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(dst)
	if err != nil {
		return err
	}
	defer out.Close()
	if _, err := io.Copy(out, in); err != nil {
		return err
	}
	return out.Close()
}
