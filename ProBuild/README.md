# IINA Pro 1.6.6

Basis: IINA 1.4.1 mit dem Patch `IINA-Pro.patch` und den Dateien in `Sources`. Gebaut wird von Hand über „Actions → IINA Pro“ oder beim Ändern von `bauen.txt` im Zweig `iina-pro-1.5`. Die Zweige älterer Fassungen bleiben unverändert.

Die Nummer steht nur in `build.sh`. Große Neuerungen: 1.3 → 1.4. Kleine Änderungen: 1.4 → 1.4.1, dafür reicht ein kurzer Bau mit `[kurz]` und dem Teil der Tests, der dazu gehört.

## Bild, Fenster und Clips

Die Effekte stehen einzeln oben im Menü „Video“, alles andere im Menü „Tools“ (`ProTools.swift`). Beides gibt es auch im Rechtsklick auf die Leiste. Welche Einträge in „Tools“ stehen und welche Tasten von IINA Pro gelten, wählt die Seite „Tools“ in den Einstellungen. Die Datei selbst wird nie verändert. Effekte gehören zu einem Video: Das nächste fängt bei null an oder bekommt zurück, was bei ihm zuletzt an war.

**Picture**

- **Smooth Playback** rechnet für jeden Moment des Bildschirms ein eigenes Bild aus den beiden Bildern daneben. Das geht mit jeder Bildrate, auch mit einer wechselnden, und bei jedem Tempo. Bei einem Szenenwechsel wird nichts vermischt. Nur mit Apples Engine (MP4, MOV).
- **Sharper 4K**, **Digicam Look**, **Blur** und **TV Look**: immer nur einer davon. Apples Engine bekommt sie über Metal (`ProLens.swift`), mpv über eigene Shader. Beide entstehen aus demselben Text (`ProShader.swift`). HDR-Filme werden dafür in normale Farben umgerechnet.
- **3D View** schätzt bei einem angehaltenen Video oder einem Bild, was vorne und was hinten ist. Das Bild folgt dann ein wenig der Maus.
- **Save as 4K** malt jedes Bild mit einem Netz neu (Real-ESRGAN, `ProFine.swift`, ab macOS 13). Dasselbe Netz arbeitet bei „Sharper 4K“, sobald das Video angehalten ist. Bei langen Videos fragt die App, ob es schneller ohne Netz gehen soll.
- **Before – After** zieht eine Linie durch das Bild: links ohne Effekte, rechts mit.
- „Save with Effects“ (Menü „Video“) speichert, was man sieht: Look, Smooth Playback, Follow, Zuschnitt, Spiegelung und Drehung. Ohne A und B das ganze Video. Bis 2560 Pixel als H.264, darüber als HEVC. ⌘E nimmt nie einen Effekt mit.

**Window**

- **Hologram** stellt die Person ohne Hintergrund vor alle Fenster, auch mehrere zugleich: Pur, Schatten, Lichtkante oder Hologramm. Ziehen verschiebt, Mausrad oder zwei Finger ändern die Größe, Rechtsklick hält an, Doppelklick macht wieder ein normales Fenster daraus. Klicks daneben gehen an das Fenster dahinter. Ist niemand im Bild, wird ab macOS 14 der Gegenstand im Vordergrund ausgeschnitten.
- **Swipe Compare** legt ein zweites Video über das erste, links von einer Linie zum Ziehen. Beide laufen gleich. Das zweite Video steht im Untermenü: gespeicherte Referenzvideos, Videos in anderen Fenstern oder eine Datei.

**Clips**

- **Seamless Loop** sucht zwei Stellen, die gleich aussehen und sich gleich bewegen, und setzt dort A und B. Bei langen Videos rund um die aktuelle Stelle.
- **Follow** macht aus einem breiten Video ein hochkantes, das der Person folgt. Bei mehreren Personen wählt ein Klick.
- **On the Beat** wechselt Clips und Bilder aus der Galerie auf die Schläge eines Liedes.
- **More Like This** zeigt in der Galerie zuerst, was dem aktuellen Clip ähnlich sieht. Verglichen wird nur auf diesem Mac.

Mit gedrückter ⌥-Taste steht im Menü „Video“ statt „All Effects Off“ **Measurements …**: fünf Sekunden messen, wie viele Bilder gezeigt und gerechnet werden und wie lange der Grafikchip braucht.

Drei trainierte Netze liegen in der App und arbeiten ohne Internet: Robust Video Matting (GPL 3.0) für das Hologramm, Depth Anything V2 Small in der Fassung von Apple (Apache 2.0) für den 3D-Blick und „realesr-general-wdn-x4v3“ von Real-ESRGAN (BSD 3-Clause, `netz/LICENSE-Real-ESRGAN.txt`) für 4K. Die ersten beiden lädt `build.sh` und vergleicht ihre Prüfsummen, das dritte liegt fertig umgewandelt in `netz` (`netz.py`). „Sharper 4K“ rechnet nach AMD FidelityFX Super Resolution 1.0 (MIT). Die Testvideos `gehen`, `frau` und `laden` in `effekte` und die Bilder in `lab/bilder` stammen aus den „sample-videos“ von Intel (CC BY 4.0), gekürzt.

**Keep und Delete** (`ProKeep.swift`, `ProExact.swift`, `ProBoxes.swift`)

- **K** gedrückt halten, solange eine gute Szene läuft (grün). ⌘E klebt die Szenen in der Reihenfolge des Videos zusammen und legt „Name – Keep“ auf den Schreibtisch. ⌘K setzt auf 0 zurück.
- **D** gedrückt halten, solange etwas läuft, das weg soll, zum Beispiel ein Intro (rot). ⌘E fragt einmal und nimmt diese Stücke aus dem laufenden Clip selbst heraus. Der alte Clip geht in den Papierkorb, der neue behält Namen, Tags, Prompt und Datum und spielt an derselben Stelle weiter. ⌘D setzt auf 0 zurück.
- Beides zusammen geht nicht: Solange von dem einen etwas markiert ist, tut die andere Taste nichts. Mit → bei gehaltener Taste springt das Band mit.
- Wer nach der letzten Szene A und B setzt, speichert A/B.
- Bildschirmaufnahmen: Dort steht ein Bild oft minutenlang. Steht eines länger als 0,1 Sekunden, wird mitten in ihm geschnitten (`Plan.settle` ändert nur die Zeiten). Prüfung: `stehend.swift`.
- Selbstkontrolle (`ProExact.check`): Jede neue Datei wird noch einmal gelesen und gemessen, bevor es grün leuchtet. Passt die Länge nicht zu den Markierungen, wird sie verworfen und es leuchtet zweimal. Bei D bleibt das Video dann unverändert.
- Die Markierungen stehen in `Keep-v1.json` und sind nach dem Beenden noch da, bis ⌘K oder ⌘D sie löscht. Wurde die Datei inzwischen geändert, gelten sie nicht mehr.
- Keine Konvertierung: In MP4 und MOV werden die Bilder und Töne Byte für Byte kopiert. Vor einem Schnitt liegen die Bilder seit dem letzten Vollbild mit in der Datei, die Schnittliste (`elst`) blendet sie aus. Bei Keep wird ein Vollbild genommen, das höchstens drei Bilder entfernt ist, dann ist nichts versteckt. A und B sind immer genau.
- MKV, WebM, TS und MP4 in vielen Stücken werden vorher in MP4 umgepackt, auch das ist nur Kopieren. Bei mehreren Sprachen bleibt die, die gerade läuft. Untertitel in der Datei gehen dabei verloren. Was MP4 nicht aufnimmt, bleibt in seinem Format und beginnt am Vollbild davor.

**Leuchten statt Kästen** (`ProGlow.swift`)

- Der Rand des Bildes leuchtet kurz auf: rot bei R, weiß bei S, grün bei ⌘E, in der Farbe der Ordner bei 1 bis 9. Einmal heißt geklappt, zweimal heißt nicht geklappt (bei R auch: der rote Tag war schon da). Eine Meldung gibt es nicht.

**Quick Sort** (Tools → Sort with the Keys 1 to 9, `ProSort.swift`)

- Eingeschaltet legt eine Zahl von 1 bis 9 das laufende Video in den Ordner, der für sie gewählt ist, und das nächste Video des alten Ordners spielt sofort. Ausgeschaltet tun die Zahlen nichts.
- Sobald eine Zahl einen Ordner hat, ist es an. Hat es geklappt, leuchtet der Rand einmal in der Farbe der Ordner dieses Macs, sonst zweimal.
- „Quick Sort Folders …“ und die Seite „Folders“ in den Einstellungen zeigen die neun Ordner. Ein Klick wählt einen, das Kreuz leert ihn. Oben steht, ob verschoben oder kopiert wird. Alles bleibt gespeichert, auch wenn ein Ordner später anders heißt.
- Nichts wird ersetzt: Gibt es den Namen schon, bekommt die Datei eine Zahl dahinter. ⌘Z holt das letzte Video zurück und spielt es. Für Bilder gilt dasselbe.

**Sprache:** Die App ist auf jedem Mac englisch, `build.sh` nimmt alle anderen Sprachen heraus. Nur die Farben der Tags heißen so wie im Finder.

**Leisten** (`ProBar.swift`, `ProQuick.swift`)

- IINA Original, IINA Pro Light, IINA Pro Dark und Original QuickTime. Jede hat in den Einstellungen („Bar“) eine eigene Deckkraft von 0 bis 100 %.
- „Original QuickTime“ ist selbst gezeichnet, mit dem Glas und den Symbolen von macOS. Sie liegt auf dem Bild und lässt sich verschieben.

**Maus**

- Das Mausrad über dem Video macht das Fenster größer und kleiner. Umstellen lässt sich das unter „Control“.
- Die Titelleiste kommt nur mit der Maus nahe am oberen Rand. Die Knöpfe Finder, Tags, Move, Copy und Trash kommen genau dann, wenn die Maus auf ihnen steht. In schmalen Fenstern sind es Zeichen statt Wörter.
- Im Vollbild kommen weder Dock noch Menüleiste. Mit F oder ESC geht es zurück.

**Links**

- „Tools → yt-dlp: Play Copied Link“ öffnet mit einem Klick die Adresse, die zuletzt kopiert wurde. ⌘⇧O geht weiterhin.
- yt-dlp und Deno (ohne das liest yt-dlp YouTube nicht mehr) liegen in `~/Library/Application Support/local.iinapro.player/yt-dlp`. Die App schaut jeden Tag nach einer neuen Fassung, prüft sie mit der Prüfsumme des Herstellers, startet sie einmal zur Probe und nimmt sie erst dann (`ProLinks.swift`).
- Öffnet sich ein Link nicht, sucht die App erst eine neuere Fassung und versucht es noch einmal. Hilft das nicht, sagt sie den Grund.

**Slide Show**

- Zwölf Übergänge, wie sie der Windows Movie Maker in den 2000ern hatte: Überblenden, Umblättern, Zersplittern, Verpixeln, Auflösen, Drehen, Umdrehen, Herz, Stern, Kreis, Schachbrett und Jalousie. Gleichmäßig, mit harten Kanten und ohne Schnickschnack.

**Gezoomte Bilder bewegen**

- Ein gezoomtes Bild verschiebt man mit gedrückter Maus. Das Fenster hält man dann oben an der Leiste, die mit der Maus am oberen Rand erscheint.

**0** springt an den Anfang und wartet dort. Sonst ändert sich nichts.

**Bild sichern**

- **S** (oder ⌘S) sichert das Bild, das man gerade sieht. **⇧S** (oder ⌘⇧S) sichert den Last frame, also das allerletzte Bild des Videos, egal an welcher Stelle man gerade ist: als PNG in voller Größe und ohne Effekte.
- Beides landet auf dem Schreibtisch. Der Last frame heißt `Last frame – <Name des Videos> – 25.12.26-07.50h.png`.
- Den Zeitangaben einer Datei wird dabei nicht geglaubt: Das Ende wird gelesen, bis kein Bild mehr kommt. Was macOS nicht öffnen kann (MKV, WebM, AVI …), liest `pro_last_picture` in `ProRemux.c`.
- Eigene Belegungen dieser Tasten bleiben, wie sie sind.

## Zwei Abspieler

- Alles, was der QuickTime Player kann, läuft über Apples Engine (AVFoundation), der Rest über mpv. Am Bild von Apple wird nichts verändert, es wird nur an seinen Platz gesetzt.
- Entschieden wird am Inhalt, nicht an der Endung (`ProFormat.swift`). MKV, WebM, WMV, ASF und FLV gehen direkt zu mpv. Bei allem anderen müssen `isPlayable` und bei jeder Spur `isDecodable` stimmen. Zu mpv gehen außerdem HEVC mit der Kennung `hev1`, AV1 und VP9 ohne passenden Decoder, MP2-Ton und jede Datei, bei der mpv mehr Tonspuren findet als Apple.
- Während Apple spielt, hält mpv die Datei ohne Spuren offen (`ProEngine.swift`). mpv bleibt so zuständig für Liste, Kapitel, A/B, Tempo, Lautstärke und Einstellungen und kann jederzeit an derselben Stelle übernehmen: bei einem Fehler, einem schwarzen Bild oder einer Funktion, die Apple nicht hat (Bildregler, Filter, Zeilensprung, Tonversatz, Equalizer). Danach macht Apple weiter.
- Welche Engine läuft, steht klein im Fenster „Inspektor“ und in den Dateiinformationen, bei mpv mit dem Grund.
- `defaults write local.iinapro.player ProOnlyMpv -bool true` schaltet Apples Engine zum Vergleichen ab.
- Testdateien: `formate`, erzeugt von `testformats.py`. `engine.sh` prüft Formate, Bedienung und den Vergleich mit dem QuickTime Player in der fertigen App.

## Leiste

- Bewegt sich die Maus im Video, ist die Leiste mit 20 % zu sehen. Steht die Maus auf ihr, hat sie die Deckkraft aus den Einstellungen. Ruht die Maus so lange, wie es in IINA eingestellt ist (normal 2,5 Sekunden), oder verlässt sie das Fenster, ist die Leiste ganz weg. Liegt die Maus auf der Leiste, bleibt sie da, auch im Vollbild. Das gilt für alle vier Leisten, bei Bildern gibt es die 20 % nicht.
- Kräftig wird sie nur, wenn die Maus dort steht, wo die Leiste selbst liegt: im Fenster 8 Punkte unter dem Bild, im Vollbild am unteren Rand. Über dem Bild bleibt alles frei. Ist unter dem Fenster kein Platz, reicht der unterste Rand des Bildes, dann rutscht das Fenster hoch oder wird kleiner und geht danach zurück.
- Im Vollbild liegt sie im schwarzen Rand. Gibt es keinen, wird das Bild kurz etwas kleiner.
- Die Balken für Lautstärke und Zeit sind immer genau gleich lang (`ProBarPlan`). In kleinen Fenstern werden die Knöpfe kleiner, in den kleinsten entfällt die Restzeit.
- Der Glastropfen erscheint nur unter der Maus, bei der Zeit oder bei der Lautstärke. A und B lassen sich verschieben. Mausrad über dem Ton ändert die Lautstärke.
- Skins: „IINA Pro Light“, „IINA Pro Dark“, „IINA Original“. Rechtsklick auf die Leiste, Menü „Tools → Leiste“ oder Einstellungen → IINA Pro.
- Name und Fensterknöpfe erscheinen mit der Maus ganz oben. Die Dateileiste (Finder, Tags, Verschieben, Kopieren, Papierkorb) kommt erst, wenn das Bild einmal angeklickt wurde, und gilt bis zum nächsten Video.
- Rechtsklick auf das Video hält an und spielt weiter. Das Menü liegt auf der Leiste.

## Zuschneiden im Player

- Video → Zuschneiden: eine Form oder „Eigene …“ mit einem Rahmen über dem Bild. An allen Kanten und Ecken ziehen, innen verschieben, außen neu aufziehen oder die Pixel eintippen. Enter übernimmt, Escape stellt alles wieder her.
- Gerechnet wird mit dem, was man sieht, und erst am Ende mit den Pixeln der Datei (`ProSource`). So stimmen auch gedrehte, gespiegelte und Videos mit breiten Pixeln.
- Ein Zuschnitt gehört nur zu seinem Video. Das nächste kommt ganz, das alte hat seinen Zuschnitt noch.
- Kleine Fenster werden dafür größer und danach wieder klein.

## Crop & Cut (⌘⇧C)

- „Free crop“: Ausschnitt und A/B als neues Video auf den Schreibtisch.
- „4:3 for tube TV“: links die Schnittkanten, rechts das Video, wie es auf dem Fernseher ankommt. Was nicht weggeschnitten wird, wird auf genau 4:3 gestreckt, die Anzeige sagt um wie viel. „Compromise“ lässt höchstens etwa 6 % stehen (200 Pixel bei Full HD), „True 4:3“ streckt gar nicht (240 Pixel).
- Das neue Video hat 720 × 576 (PAL) oder 720 × 480 Zeilen (NTSC) mit den Pixeln des Fernsehers (16:15 oder 8:9), H.264 und AAC. Movian auf der PS3 liest nur die Größe und die Pixelform, keine Schnittkanten links und oben, darum wird wirklich zugeschnitten. Die Werte für HandBrake stehen darunter.
- Die Datei heißt wie das Original mit „-PAL“ (oder „-NTSC“) am Ende. Eine Auflösung im Namen wird zu FS (Fullscreen): `titanic.german.1997.1080p.mp4` → `titanic.german.1997.FS.-PAL.mp4`.
- „Copy“ legt die Werte für HandBrake in die Zwischenablage. „Save“ schreibt eine neue Datei auf den Schreibtisch, die Quelle bleibt unverändert. Es bleibt der Ton, der im Player zu hören ist.
- A und B kommen aus dem Player oder werden im Fenster gesetzt. „Keep Selection“ oder „Remove Selection“, die übrigen Teile schließen direkt aneinander an.
- Filme, die macOS nicht selbst öffnet (MKV, TS, AVI …), werden vorher mit FFmpeg umgepackt (`ProRemux.c`), ohne das Bild neu zu kodieren. Vorher werden zwei Sekunden probiert: Kann macOS das Bild nicht lesen (VP9, AV1, H.264 mit 10 Bit, VP8 …), wird es in sehr hoher Qualität neu geschrieben, das dauert länger. Die Zwischendatei verschwindet danach. Dasselbe gilt für „Join List“.

## Liste zusammenfügen

- Knopf unter der Wiedergabeliste: alle Videos in dieser Reihenfolge als `merged-24.12.26-05.06h.mp4` auf den Schreibtisch.
- Passen die Videos zusammen (Größe, Codec, Farben), werden Bild und Ton Byte für Byte kopiert (`ProBoxes.join`), auch bei Dateien aus Keep. Passt nur der Ton nicht, wird nur er neu geschrieben, mit so vielen Kanälen wie der reichste Clip.
- Geht der Ton nach dem letzten Bild weiter, bleibt das Bild so lange stehen. Jede neue Datei wird gemessen und an jeder Nahtstelle gelesen, sonst gilt sie nicht.
- Passen die Bilder nicht zusammen, werden sie neu geschrieben: H.264, bei 10 Bit oder HDR HEVC, mit mindestens der doppelten (HEVC: anderthalbfachen) Datenrate der Clips. Dann bestimmt das breiteste die Form und das höchste die Höhe, die anderen bekommen schwarze Balken. Nichts wird abgeschnitten.
- Eine Frage kommt nur bei mehr als 20 Videos oder wenn eine Datei nicht lesbar ist. „Join Clips“ in der Galerie arbeitet nach derselben Regel.
- Solange ein Video gespeichert wird, schläft der Mac nicht ein, und die App fragt vor dem Beenden nach.

## Prompts und Referenzen

- Grundlage ist die mit SingleFile gespeicherte Seite. Zuweisen: Rechtsklick im Finder auf Video, Bild oder Ton → „Prompt und Referenzen verbinden“. Ist die HTML mitmarkiert, geht es ohne Fenster. Oder die HTML auf das laufende Video, ein Bild oder eine Kachel der Galerie ziehen.
- Mehrere HTMLs und Dateien zusammen werden am Inhalt gepaart. Was nicht eindeutig passt, bleibt liegen.
- Gelesen werden Prompt, Einstellungen, benutzte Dateien, Ergebnis und übrige Medien der Seite. Name, Mail und Bild des Kontos werden entfernt.
- Gespeichert wird verschlüsselt (AES-GCM) in `~/Library/Application Support/local.iinapro.player/Seiten`. Der Schlüssel `key` liegt daneben. Für eine Sicherung den ganzen Ordner kopieren. Die HTML kommt erst in den Papierkorb, wenn alles zurückgelesen und verglichen wurde.
- Die Originalseite öffnet sich ohne Netz und ohne JavaScript. „Export“ legt sie als HTML mit dem Namen der Datei auf den Schreibtisch.
- Die Marke hängt als erweitertes Attribut an der Datei und folgt ihr. Geht sie verloren, wird die Datei am Inhalt des Ergebnisses erkannt.

## Bilder

- Alle Formate, die macOS lesen kann, dazu bewegte GIF und WebP. Ein Bild bringt seinen Ordner mit, mehrere markierte Bilder bleiben unter sich.
- ← → blättern, Mausrad zoomt, Ziehen verschiebt, Doppelklick setzt zurück oder schaltet Vollbild. Leertaste startet die Diashow.
- Einstellungen → IINA Pro → „Open all images with IINA Pro“ macht die App zum Standard. Ab macOS 26.4 fragt das System bei jedem Format nach, darum kommen dort erst JPG, PNG, WebP, HEIC und GIF und die seltenen nur auf Wunsch.
- 12 Übergänge, Dauer oder „As long as the song“, mehrere Lieder nacheinander.

## Mehrere Dateien zusammen öffnen

- Zwei oder mehr markierte Dateien öffnen sich in einem Fenster als eine Wiedergabeliste. Der Ordner zählt dann nicht. Gemischte Auswahl: Videos und Töne kommen in die Liste, Bilder in ihr eigenes Fenster.
- Die Reihenfolge ist die der Auswahl, die zuerst markierte Datei läuft zuerst. Das gilt für den Finder, das Ziehen auf die App und den eigenen Öffnen-Dialog.
- Die Liste bleibt beim Beenden erhalten und kommt mit der letzten Sitzung zurück.

## Entfallen

Prompt-Kasten aus 1.1 (alte Einträge werden beim ersten Start gelöscht), Standbild bei „Weiter“, Zeitleistenvorschau, Untertitel, Musikmodus, Verlauf und zuletzt geöffnete Dateien, Plug-ins, Abfrage der Mitwirkenden im Netz.

## Weiter aus 1.1

⌘E sichert die Szenen von **Keep** oder den A/B-Bereich (auch bei Tondateien), immer 1:1 kopiert. Danach steht im Kasten links „Play Now“ (spielt die neue Datei in einem eigenen Fenster) und rechts „Show in Finder“, das X schließt ihn. ⌘G öffnet die Galerie mit Suche, Filter und „Join Clips“.

# Funktionen aus 1.0

## Schnellzugriff

| Bedienung | IINA Pro im Standardprofil |
|---|---|
| ⌘⇧C | Crop & Cut für das aktive Video öffnen. ⇧ ist die Umschalttaste. |
| ⌘G | Einfache Galerie des aktuellen Ordners öffnen. |
| Enter oder Ziffernblock-Enter | Nächstes Video. Bei der Standardsortierung von 5 zu 4. Enter war bisher für Vollbild belegt. |
| Rückschritt ⌫ | Vorheriges Video. Bei der Standardsortierung von 5 zu 6. |
| Klick rechts bzw. links neben Play | Nächstes bzw. vorheriges Video. Die Buttons bedienen ab Werk die Wiedergabeliste statt der Geschwindigkeit. |
| L ohne Umschalttaste | A setzen, B setzen und wiederholen, beim dritten Mal löschen. Der Buchstabe lässt sich im Menü IINA Pro ändern. |
| ⌘A im Videofenster | Wenn mindestens ein Video läuft, alle pausieren. Sind alle pausiert, alle starten. Die Auswahl in Textfeldern bleibt erhalten. |
| ⌘Ä | Alle Videos ab null starten. Aktive A/B-Punkte werden ausgesetzt und lassen sich über das Menü wieder aktivieren. Der Start erfolgt nacheinander, ohne Garantie auf Bildsynchronität. |
| ⌘⌫ | Aktive lokale Videodatei ohne Nachfrage in den Papierkorb legen. Funktioniert auch bei pausierter Wiedergabe. |
| 1 bis 9, wenn **Quick Sort** an ist | Das Video in den Ordner dieser Zahl legen, das nächste spielt sofort. |
| ⌘R | Dem laufenden Video einen neuen Namen geben. |

**Wie im Original** bleiben die Pfeiltasten zum Spulen und Doppelklick für Vollbild. Der ursprüngliche A/B-Befehl ⌘L bleibt zusätzlich verfügbar. Die Lautstärke bleibt pro Fenster unabhängig.

## App und Oberfläche

- Der Player behält das IINA-Design. Eigenständiger Name, eigene App-Kennung, eigene Einstellungen, separates Datenverzeichnis und das ausgewählte dunkelblaue Glas-Icon sind vorgesehen. IINA Pro verwendet das URL-Schema iinapro und bezieht keine automatischen Original-IINA-Updates.
- Neue Menüs heißen **IINA Pro**, **Sessions** und **Files**. Eine ausblendbare Dateileiste erscheint oben im aktiven Videofenster, sofern genug Platz vorhanden ist.
- Die Original-App kann installiert bleiben. Die parallele Installation muss noch auf beiden Macs geprüft werden.

## Sitzungen und einzelne Videos

- Beim normalen Start werden die beim Beenden offenen lokalen Videofenster **pausiert** geladen. Zuvor einzeln geschlossene Fenster fallen heraus. Wenn eine Datei direkt geöffnet wird, hat sie Vorrang vor der automatischen Wiederherstellung.
- Gespeichert werden Fensterrahmen, Bildschirm, Stapelreihenfolge, Minimierung, Vollbild, Fenstersperre und Vordergrundstatus. Bei geändertem Bildschirm wird die Lage angepasst. Vollbild, Spaces und Reihenfolge sind noch praktisch zu prüfen.
- Die automatische Sitzung wird ungefähr alle 15 Sekunden, beim Schließen eines Fensters und vor dem Beenden gesichert. Eine vorige Version dient als Reserve. Bei einer fehlenden Festplatte können die fehlenden Videos nach dem Anschließen erneut geöffnet werden.
- Benannte Sitzungen lassen sich sichern, zusätzlich öffnen (angehalten oder gleich spielend), mit den offenen Fenstern aktualisieren, umbenennen und löschen. Pro Fenster sind Dateizuordnung, Start bei null, Reihenfolge und Entfernen möglich. Entfernen aus einer Sitzung lässt die Datei unangetastet.
- Manuelle lokale Wiedergabelisten und auf Wunsch die Reihenfolge benannter Sitzungen werden anhand der Dateipfade rekonstruiert. Normale Ordnerlisten werden neu eingelesen.
- Unabhängig von Sitzungen merkt sich die App pro Dateipfad Zeit, A/B-Punkte, Lautstärke, Stummschaltung, Tempo, Zoom, Bildverschiebung, Drehung, Spiegelungen, Beschnittvorgabe, Spur-IDs, Untertitelsichtbarkeit, eine externe Untertiteldatei und Verzögerungen. Vollständig abgespielte Videos starten regulär wieder am Anfang. Sitzungswerte haben Vorrang.
- A/B-Ausschnitte lassen sich pro Datei benennen, wiederholen, umbenennen und löschen. Dabei werden Zeitmarken gespeichert. Mit ⌘⇧C lässt sich der aktive A/B-Bereich exportieren.
- Die automatische Sitzung sowie Dateidaten und A/B-Ausschnitte haben getrennte Löschbefehle. Benannte Sitzungen und der übliche IINA-Verlauf bleiben separat. Lokale Sitzungsdateien enthalten Pfade. Das Abschalten des Merkens löscht vorhandene Daten nicht automatisch.

## Fenster und Ordner

- Modus B hält bei wechselnden Seitenverhältnissen die Diagonale der zuletzt manuell gewählten Größe möglichst konstant. Mindestmaß und Bildschirmfläche setzen Grenzen. Position und Größe lassen sich sperren.
- Automatisches Raster, übereinander, nebeneinander, zwei oder drei Spalten. Abstand optional. Gesperrte, minimierte und Vollbildfenster bleiben aus dem Raster heraus.
- Bei einem einzeln geöffneten lokalen Video werden im automatischen Ordnermodus die Videos des Ordners nach Hinzufügedatum absteigend sortiert. Bei Gleichstand entscheidet der Name. Richtung und Sortierart lassen sich je Ordner merken.
- Weitere Sortierarten sind Erstellungsdatum, Änderungsdatum, Dateiname, Größe, Dauer, Auflösung, Aufnahmedatum und Zufall. Fehlendes Hinzufüge- oder Aufnahmedatum fällt auf das Erstellungsdatum zurück. Fehlende Dauer oder Auflösung wird hinten einsortiert.
- Unterordner sind optional. Die automatische Überwachung betrifft den geöffneten Hauptordner. Manuelle Listen sollen erhalten bleiben. Optional gibt es eine Positionsanzeige und zyklisches Weiterblättern.

## Dateien verwalten

- Die Dateileiste bietet Finder, Tags, Verschieben, Kopieren und Papierkorb. Im Menü stehen zusätzlich Umbenennen, Pfad kopieren und Dateiinformationen. „Tags“ öffnet eine Liste unter dem Knopf: oben die sieben Farben des Finders, darunter alle anderen Tags, die der Finder kennt oder die an Dateien hängen. Ein Klick setzt den Tag oder nimmt ihn weg. Ganz unten schreibt man einen neuen, der Punkt daneben wählt seine Farbe, Enter hängt ihn sofort an die Datei (`ProTags.swift`).
- Kopieren und Verschieben teilen sich zehn zuletzt erfolgreich genutzte Zielordner. Die Liste beginnt leer. Erneute Nutzung setzt einen Ordner nach oben. Beim elften verschiedenen Ziel entfällt der älteste Eintrag. Der Verlauf lässt sich leeren.
- Dauerhaft angeheftete **Zielordner** sind separat. Sie haben keine Tastenkürzel. Es gibt keine Herz-Favoriten für Videos. Nicht erreichbare Ziele sind deaktiviert. Namenskonflikte sollen ohne Überschreiben abbrechen.
- Nach Verschieben oder Papierkorb wird standardmäßig weitergeschaltet. Kopieren lässt das Video weiterlaufen. Diese drei Verhaltensweisen sind einzeln einstellbar. Bei deaktiviertem Weiterschalten nach Papierkorb schließt das Fenster.
- Für den Papierkorb prüft der Code unter anderem Fokus, Dialoge, Textfelder, Datei-Identität, Wiederholung und laufende Dateiaktionen. Der bisherige Befehl zum endgültigen Löschen der aktuellen Videodatei wird ebenfalls zum Papierkorb umgeleitet.
- Rückgängig über das Fenster und bis zu 20 wiederherstellbare Einträge im Dateimenü während eines App-Laufs, sofern macOS die nötigen Dateiinformationen liefert. Zielname und Ursprungsordner werden geprüft. Diese Zahl bezieht sich auf die Rückholfunktion, nicht auf die Größe des Mac-Papierkorbs.

## Alle 18 Schalter in den Einstellungen

| Einstellung | Vorgabe |
|---|---|
| Open the Last Session Paused | Ein |
| Remember Settings of Each File | Ein |
| Remember Picture, Zoom and Rotation | Ein |
| Remember Volume and Speed | Ein |
| Remember Audio Track and Delay | Ein |
| Remember Time and A/B Points | Ein |
| Start Over at the End of the Folder | Ein |
| Include Subfolders When Opening | Aus |
| Watch the Folder for Changes | Ein |
| Number in the Title Bar | Aus |
| Next Video after Moving | Ein |
| Next Video after Copying | Aus |
| Next Video after Moving to Trash | Ein |
| Gaps in the Window Grid | Ein |
| Shared Keys ⌘A and ⌘Ä | Ein |
| Keep the Window Diagonal for the Next Video | Ein |
| Hide the File Bar | Aus |
| Save the Order in Named Sessions | Ein |

## Einfache Galerie · Modus B

„Tools → Ordnergalerie …“ oder ⌘G zeigt den aktuellen Ordner in der gewählten Reihenfolge mit bis zu drei Spalten. Das Kürzel ist vorläufig. Nach 0,4 Sekunden über einer Kachel startet eine stumme Vorschau in Schleife. Bei einer Minute Laufzeit zeigt sie die Sekunden 0–5, 20–25 und 55–60. Bei kurzen Videos verkürzen sich die Abschnitte. Verlässt die Maus die Kachel, stoppt die Vorschau.

Klick öffnet das Video im bisherigen Player, ⌘-Klick in einem neuen Fenster. Esc schließt die Galerie. Die Vorschau läuft nur in IINA Pro. Finder-Symbole bleiben unverändert.

## Duplikate und Ausschnitte · Stufe 3

Wähle „Tools → Duplikate und Ausschnitte suchen …“ und einen oder mehrere Ordner. Die Suche berücksichtigt direkt enthaltene Videos und überspringt Unterordner und versteckte Dateien. Sie löscht nichts.

- „Identical file contents“ bedeutet, dass die Dateiinhalte übereinstimmen.
- „Mögliche Übereinstimmung“ beruht auf einem Bildvergleich pro Sekunde. Die Liste zeigt beide Pfade, die geschätzte Länge und die Startzeiten. So kann auch ein kürzerer Ausschnitt mit anderer Auflösung oder Kompression auffallen. Eine direkte Gegenüberstellung mit zwei Playern steht noch aus.

Der Vergleich braucht mindestens sechs passende Bildproben und erkennbare Bewegung. Kurze, nahezu statische oder zeitlich veränderte Szenen können fehlen. Ähnliche Bilder können falsche Treffer liefern. Große Ordner können lange dauern. Der Scan lässt sich abbrechen.

## Geprüft wird

`build.sh` rechnet vor dem Bau alles ohne Fenster durch (`test_core.swift`, `test_logic.c`). Danach bedient `smoke.sh` die fertige App auf einem Mac bei GitHub wie ein Mensch, mit Maus und Tastatur, und macht Bilder davon. `engine.sh` vergleicht Apples Engine mit dem QuickTime Player, `neu.sh` prüft das Neue aus 1.4 und misst bei jedem Zuschnitt an einem Raster, ob das Bild auf den Pixel stimmt. `effekte.sh` prüft das Neue aus 1.5. In `lab` liegen kleine Versuche für einzelne Teile. Sie laufen, wenn sich `lab/start.txt` ändert, und kommen nie in die fertige App. Nicht prüfbar sind dort: Ton mit den Ohren, HDR auf einem echten Bildschirm, eine echte PS3 mit Röhre.
