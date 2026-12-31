"""Static release checks. Run against a patched source tree."""
import re, sys, json, re
from pathlib import Path
src = Path(sys.argv[1])
def swift(name):
    return (src/'iina'/f'{name}.swift').read_text()
keys = (src/'iina/config/iina-default-input.conf').read_text().splitlines()
for key, action in [('ENTER','playlist-next'),('KP_ENTER','playlist-next'),('BS','playlist-prev'),('l','ab-loop'),('LEFT','seek -5'),('RIGHT','seek 5')]:
    assert [' '.join(line.split()[1:]) for line in keys if line.split()[:1]==[key]]==[action]
assert 'PRODUCT_BUNDLE_IDENTIFIER = local.iinapro.player\n' in (src/'Configs/iina.xcconfig').read_text()
assert 'PRODUCT_NAME = IINA Pro\n' in (src/'Configs/iina.xcconfig').read_text()
assert 'local.iinapro.player.$(TARGET_NAME)' in (src/'Configs/OpenInIINA.xcconfig').read_text()
app = swift('AppDelegate') + swift('ProGallery') + swift('ProCore') + swift('ProCrop')
assert app.index('ProSessions.shared.save(quit: true)') < app.index('menuController.disableAllMenus()')
assert 'if session { p.pause() }' in app
assert 'if quit { ending = true' in app
assert 'ProSessions.shared.save(excluding: player)' in swift('MainWindowController')
assert 'let pause = proPending != nil ||' in swift('PlayerCore')
files = swift('MainMenuActions').split('final class ProFiles')[1]
trash = files.split('func trashVideo')[1].split('private func transfer')[0]
assert 'removeItem(' not in files
assert 'trashItem(' in files and trash.index('Self.source(p)') < trash.index('try discard(url,w)') < trash.index('p.playlistRemove')
for constraint in ['NSApp.isActive','w.isKeyWindow','w.attachedSheet == nil','p.info.state.loaded','MPVProperty.path','event.isARepeat','list.prefix(10)']:
    assert constraint in files
icons=json.loads((src/'iina/Assets.xcassets/AppIcon.appiconset/Contents.json').read_text())
assert set(i['filename'] for i in icons['images']) == {f'icon_{n}x{n}{s}.png' for n in (16,32,128,256,512) for s in ('','@2x')}
print('OK: key bindings, identifiers, session hooks, file guards, icon slots')
# Check action spelling and number of arguments for custom Cocoa menus.
selectors=set()
for block in (app.split('final class ProSessions:')[1], files):
    for match in re.finditer(r'#selector\((\w+)(\(_:\))?\)',block):
        name=match[1]
        method=re.search(r'@objc\s+(?:private\s+)?func '+name+r'\(([^)]*)\)',block)
        assert method and bool(method[1])==bool(match[2]),name
        selectors.add(name)
assert len(selectors)>=20
optionText=app.split('enum ProOption:')[1].split('var title:')[0]
options=[name.strip() for group in re.findall(r'case ([^\n]+)',optionText) for name in group.split(',')]
allSwift='\n'.join(p.read_text() for p in (src/'iina').glob('*.swift'))
assert 'preview' not in options
for option in options:
    assert 'case .'+option+':' in app and ('ProOption.'+option+'.enabled' in allSwift or option=='disableBar'),option
for name in ['pro_height','pro_cell','pro_neighbor','pro_compare','pro_can_trash','pro_group_command','pro_recent_slot']:
    assert name+'(' in allSwift
assert 'ProBridge.h' in (src/'Configs/iina.xcconfig').read_text()
assert 'ProLogic.h' in (src/'iina/ProBridge.h').read_text()
assert 'proLoop(0,0)' in app and 'proSuspended' in app
assert 'PlayerCore.active.proRefresh()' in files
assert 'Self.identity(url)' in files
assert 'setWindowFloatingOnTop' in swift('PlayerCore')
assert 'confirm(' in app.split('@objc private func deleteNamed')[1].split('func moved')[0]
assert 'removeItem(at:' not in swift('MainMenuActions').split('@objc func menuDeleteCurrentFile')[1].split('// MARK: - Control')[0]
print('OK:',len(selectors),'unique selector names and',len(options),'option references')
core = swift('PlayerCore')
mpv = swift('MPVController')
for token in ['pro_resume_time(', 'pro_completion_current(', 'pro_undo_allowed(']:
    assert token in allSwift, token
assert 'MPV_END_FILE_REASON_EOF' in mpv and 'finished:finished' in mpv
assert 'proLastVideo' in core and 'ProSessions.shared.departed(old' in core
assert 'fileResourceIdentifierKey' in files
undo=files.split('private func restoreTrash(')[1].split('private func addUndoMenu')[0]
assert undo.index('pro_undo_allowed(') < undo.index('moveItem(at:') < undo.index('undoStack.remove')
assert 'removeItem(' not in undo
assert 'let originalItems = items' in app
assert 'if !writeStore() { named[name] = originalItems }' in app
assert app.index('store = try decode(location)') < app.index('store = try decode(backup)')
assert app.count('writeStore(purgePrevious:true)') == 2
assert 'Data(contentsOf:file)' in app and 'options:.atomic' in app
print('OK: session recovery hooks, file transitions, guarded undo and editing links')
assert not any("Shift+Meta+c chapter-panel" in k for k in keys)
assert 'chapterPanel.isHidden = true' in swift('MenuController')
assert 'chaptersBtn.title = "Crop & Cut"' in swift('PlaylistViewController')
assert 'switchToTab(.chapters)' not in swift('PlaylistViewController')
for part in ['pro_overlap(', 'pro_teaser(', 'pro_span(', 'Remove Selection', 'Keep Selection', 'AVAssetExportSession', 'AVPlayerLooper', 'ProGalleryWindow', 'openProEditor()']:
    assert part in app, part
# The app speaks one language. The names of the Finder's tags are the only exception.
german = re.compile('[äöüßÄÖÜ„]|\\b(und|der|die|das|nicht|wird|Datei|Ordner|Bild|Fenster|Speichern|Abbrechen)\\b')
for f in sorted((src/'iina').glob('Pro*.swift')):
    for n, line in enumerate(f.read_text().split('\n'), 1):
        if line.strip().startswith('//') or 'case "de"' in line or 'case "tr"' in line: continue
        for text in re.findall(r'"((?:[^"\\\\]|\\\\.)*)"', line):
            assert not german.search(text), (f.name, n, text)
print('OK: editor, chapter replacement, gallery, duplicate search hooks')

new = swift('ProPromptUI') + swift('ProCore')
for part in ['AES.GCM', 'ProCompare', 'static func still(', 'IINAProOffline', 'recycle(', 'allowsContentJavaScript = false']:
    assert part in new, part
for gone in ['Vom letzten übernehmen', 'ProPromptWindow', 'proHover', 'ProPromptStore']:
    assert gone not in allSwift, gone
assert 'SecItem' not in new and 'Keychain' not in new
project = (src/'iina.xcodeproj/project.pbxproj').read_text()
made = re.findall(r'(?m)^\t\t([0-9A-F]{24}) /\* [^\n]*\{isa = ', project)
assert len(made) == len(set(made)), [i for i in set(made) if made.count(i) > 1]
for name in sorted(p.stem for p in (src/'iina').glob('Pro*.swift')):
    assert project.count(name + '.swift in Sources */') == 2, name
assert 'addPrompt' in (src/'iina/Info.plist').read_text() and 'func addPrompt(' in app
# Nothing is stored before the page could be read back, and the page goes to the trash only after that.
build = swift('ProCore').split('func build(')[1].split('func drop(')[0]
assert build.index('store(found.data') < build.index('hash(data: try data(item.id))') < build.index('data(page.html) == slim')
finish = new.split('private func finish(_ built')[1].split('private static var sound')[0]
assert finish.index('store.link(') < finish.index('trash.append(html)') < finish.index('recycle(trash)')
assert 'removeItem' not in finish
# What IINA Pro leaves out
assert 'IINA_ENABLE_PLUGIN_SYSTEM = false' in app
assert 'api.github.com' not in swift('AboutWindowController')
assert 'PrefSubViewController()' not in app and 'autoSearchOnlineSub()\n      } catch' not in core
assert 'guard ProTrim.musicMode' in core and 'TrackSelection.sid, "no"' in mpv
# Several files chosen together: one list, in the order of the choice, without their folders
several = core.split('static func openURLs(')[1].split('// MARK: - Fields')[0]
assert 'let several = media.count > 1' in several and 'shouldAutoLoad: !several' in several and 'ProImageWindow.open(pictures, alone: several)' in several
assert 'reduce' not in several and 'sorted' not in several
playable = swift('DraggingDetect').split('func getPlayableFiles(')[1].split('func hasSubtitleFile')[0]
assert playable.index('inside.sorted') < playable.index('seen.insert') and 'Array(Set(' not in playable
assert app.count('ProPickOrder(panel)') == 1 and swift('Utility').count('ProPickOrder(panel)') == 1
print('OK: prompts, pictures, bar and everything that was taken out')

# Two engines: choices that only mean one film never stay in mpv, and Apple's picture is never changed.
engine = swift('ProEngine')
for name in ['vid', 'aid', 'track-auto-selection', 'hwdec']:
    assert 'realSet("' + name + '"' not in engine and 'realSet("file-local-options/' + name + '"' in engine, name
for word in ['CIFilter', 'ideoComposition', 'pixelBufferAttributes', 'compositingFilter', 'ItemVideoOutput']:
    assert word not in engine, word
assert mpv.count('player.engine.value(name)') == 4 and mpv.count('player.engine.set(name') == 4
assert mpv.count('player.engine.command(') == 1 and mpv.count('player.engine.line(') == 1
assert engine.count('actionAtItemEnd = twins.isEmpty ? .pause : .advance') == 1
print('OK: Apple and mpv')

# Cutting the picture, 4:3 for tube televisions and one movie from the whole list
crop = swift('ProCrop')
assert 'class ProEditor' not in allSwift and 'ProCutter.show(' in app
opening = engine.split('private func opening()')[1].split('private func decide(')[0]
assert opening.index('dropCrop()') < opening.index('ProCheck(url)')
assert 'mode == .crop { proCut(); return }' in swift('MainWindowController')
assert crop.count('MPVFilter.crop(') == 1 and core.count('MPVFilter.crop(') == 0
assert 'menu(for' not in swift('VideoView')
window = swift('MainWindowController')
assert 'proClicked' not in window and 'guard place.contains(mouse) else' in window and window.count('ProFullScreen.options') == 3
# The film that is changed by ⌘E: the old one goes to the trash, is never deleted, and comes back if something fails.
over = swift('ProKeep').split('static func replace(')[1].split('/// ⌘E.')[0]
assert over.index('trashItem(at: old') < over.index('moveItem(at: wait, to: old)') and 'removeItem(at: old' not in over and 'moveItem(at: back, to: old)' in over
assert not (src/'iina/ProIntro.swift').exists() and 'skipIntro' not in allSwift
assert 'ProMerge.list(player)' in swift('PlaylistViewController')
movies = swift('ProMovies')
assert 'AVVideoPixelAspectRatioKey' in movies and 'AVVideoCodecType.h264' in movies and movies.count('AVVideoCodecType.h264') == 2
# The only files that are ever deleted here are our own temporary ones.
copy = movies.split('final class ProCopy')[1].split('class ProMovieTask')[0]
assert 'folder = FileManager.default.temporaryDirectory' in copy and copy.count('removeItem(at: url)') == 2 and movies.count('removeItem(at: url)') == 2
assert 'hasPrefix(mark) { try? fm.removeItem(at: file) }' in copy and movies.count('removeItem(at: ') == 7 and 'deinit { leftovers.forEach { try? FileManager.default.removeItem(at: $0) } }' in movies and 'removeItem(at: piece)' in copy
assert (src/'iina.xcodeproj/project.pbxproj').read_text().count('ProRemux.c in Sources */') == 2 and 'ProRemux.h' in (src/'iina/ProBridge.h').read_text() and 'ProCopy.install()' in app
print('OK: crop, tube televisions, merged list')

# Effects, windows and clips: films are only read, and everything that is asked of the graphics chip exists.
own = {n: swift(n) for n in ['ProShader', 'ProLens', 'ProMagic', 'ProRender', 'ProHolo', 'ProDepth', 'ProWindows', 'ProClips', 'ProTakt', 'ProFinders']}
for name, text in own.items():
    for word in ['moveItem', 'trashItem', 'replaceItem', 'forWritingTo', 'forUpdating', 'setResourceValues']:
        assert not re.search(r'\b' + word, text), (name, word)
    for line in text.splitlines():
        # Only the own temporary files
        assert 'removeItem' not in line or 'temps' in line or 'hold.forEach' in line or 'shader.map' in line, line
assert own['ProRender'].count('ProProgress.desktop()') == 1 and own['ProTakt'].count('ProProgress.desktop()') == 1
steps = set(re.findall(r'//# pass (\w+)', own['ProShader'])) | {n + str(i) for n in re.findall(r'//# four (\w+)', own['ProShader']) for i in range(4)}
used = set(re.findall(r'draw\("(\w+)"', ''.join(own.values()))) | set(re.findall(r'"([A-Z0-9]+)"', own['ProLens'].split('static let steps = [')[1].split(']')[0]))
assert used <= steps, used - steps
# Whatever only newer systems know has a check in front of it.
assert own['ProRender'].count('#if arch(arm64)') == own['ProRender'].count('#endif') and 'VTSuperResolution' not in own['ProRender'].split('#if arch(arm64)')[0]
assert 'ProLab' not in allSwift
for net in ['ProMatte', 'ProDepth']:
    assert f'forResource: "{net}"' in allSwift
assert 'magic.reset()' in core and 'magic.load(magic)' in app
print('OK: effects, windows and clips')
