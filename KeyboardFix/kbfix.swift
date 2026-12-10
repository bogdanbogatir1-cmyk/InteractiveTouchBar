// Copies the system "Ukrainian-PC" layout into a custom .keylayout with і↔и swapped,
// installs it in ~/Library/Keyboard Layouts and switches the user over to it.
//   kbfix make <out.keylayout>     – generate the file
//   kbfix enable <out.keylayout>   – register + enable + select it, disable Ukrainian-PC
import Carbon
import Foundation

let sourceID = "com.apple.keylayout.Ukrainian-PC"
let swap: [Character: Character] = ["і": "и", "и": "і", "І": "И", "И": "І"]

func inputSource(_ id: String) -> TISInputSource? {
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
    return list?.first
}

func make(_ out: String) {
    guard let src = inputSource(sourceID),
          let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else {
        fatalError("Ukrainian-PC not found")
    }
    let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data

    // (map index, Carbon modifier bits, modifier XML, swap letters?)
    let maps: [(UInt32, String, Bool)] = [
        (0, "", true),
        (UInt32(shiftKey), "anyShift caps?", true),
        (UInt32(alphaLock), "caps", true),
        (UInt32(optionKey), "anyOption caps?", true),
        (UInt32(shiftKey | optionKey), "anyShift anyOption caps?", true),
        (UInt32(cmdKey), "command anyShift? caps? anyOption? anyControl?", false),
        (UInt32(controlKey), "anyControl anyShift? caps? anyOption?", false),
    ]

    func esc(_ s: String) -> String {
        s.unicodeScalars.map { String(format: "&#x%04X;", $0.value) }.joined()
    }

    var xml = """
    <?xml version="1.1" encoding="UTF-8"?>
    <!DOCTYPE keyboard SYSTEM "file://localhost/System/Library/DTDs/KeyboardLayout.dtd">
    <keyboard group="7" id="19967" name="Ukrainian (і-и fix)" maxout="2">
    <layouts><layout first="0" last="255" modifiers="mods" mapSet="maps"/></layouts>
    <modifierMap id="mods" defaultIndex="0">

    """
    for (i, m) in maps.enumerated() {
        xml += "<keyMapSelect mapIndex=\"\(i)\"><modifier keys=\"\(m.1)\"/></keyMapSelect>\n"
    }
    xml += "</modifierMap>\n<keyMapSet id=\"maps\">\n"

    data.withUnsafeBytes { buf in
        let layout = buf.baseAddress!.assumingMemoryBound(to: UCKeyboardLayout.self)
        for (i, m) in maps.enumerated() {
            xml += "<keyMap index=\"\(i)\">\n"
            for code in 0..<128 {
                var dead: UInt32 = 0
                var len = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let st = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown),
                                        (m.0 >> 8) & 0xFF, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &len, &chars)
                // skip empty output and NUL (not allowed even as an XML 1.1 char reference)
                guard st == noErr, len > 0, chars[0] != 0 else { continue }
                var s = String(utf16CodeUnits: chars, count: len)
                if m.2, s.count == 1, let c = s.first, let r = swap[c] { s = String(r) }
                xml += "<key code=\"\(code)\" output=\"\(esc(s))\"/>\n"
            }
            xml += "</keyMap>\n"
        }
    }
    xml += "</keyMapSet>\n</keyboard>\n"
    try! xml.write(toFile: out, atomically: true, encoding: .utf8)
    print("written \(out)")
}

func enable(_ path: String) {
    // User-level install: no sudo, nothing touches the (OCLP-patched) system volume.
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keyboard Layouts")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let dest = dir.appendingPathComponent("Ukrainian-ifix.keylayout")
    try? FileManager.default.removeItem(at: dest)
    try! FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: dest)
    let url = dest as CFURL
    print("register:", TISRegisterInputSource(url))
    let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
    let all = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
    guard let mine = all.first(where: {
        let n = TISGetInputSourceProperty($0, kTISPropertyLocalizedName)
        return n.map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String }?.contains("і-и fix") == true
    }) else { print("custom layout not visible yet – log out/in"); exit(2) }
    print("enable:", TISEnableInputSource(mine), "select:", TISSelectInputSource(mine))
    if let old = inputSource(sourceID) { print("disable Ukrainian-PC:", TISDisableInputSource(old)) }
}

let args = CommandLine.arguments
switch args.count > 2 ? args[1] : "" {
case "make": make(args[2])
case "enable": enable(args[2])
default: print("usage: kbfix make|enable <file.keylayout>")
}
