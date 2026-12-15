// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct YouTubeDownloaderStrings {
    let pageTitle: String
    let hubDescription: String
    let urlSection: String
    let urlPlaceholder: String
    let pasteButton: String
    let modeLabel: String
    let modeVideo: String
    let modeAudio: String
    let qualityLabel: String
    let audioFormatLabel: String
    let playlistToggle: String
    let playlistCaption: String
    let saveFolderLabel: String
    let chooseFolderButton: String
    let openFolderButton: String
    let downloadButton: String
    let cancelButton: String
    let engineSection: String
    let ytdlpLabel: String
    let ffmpegLabel: String
    let installEngineButton: String
    let updateEngineButton: String
    let recentSection: String
    let revealButton: String
    let emptyRecent: String
    let noticeCaption: String
}

extension FeatureStrings {
    static func youtubeDownloader(_ language: AppLanguage) -> YouTubeDownloaderStrings {
        switch language {
        case .ko: return .ko
        case .enUS: return .en
        case .ja: return .ja
        case .zhHans: return .zhHans
        case .zhTW, .zhHK: return .zhTW
        case .de: return .de
        case .es: return .es
        case .fr: return .fr
        case .it: return .it
        case .ptBR: return .ptBR
        case .ru: return .ru
        case .sk: return .sk
        case .tr: return .tr
        case .uk: return .uk
        }
    }
}

private extension YouTubeDownloaderStrings {
    static let en = YouTubeDownloaderStrings(
        pageTitle: "YouTube Downloader",
        hubDescription: "Paste a YouTube URL to download video (MP4) or audio (M4A, MP3, WAV) directly to your Mac.",
        urlSection: "Download",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Paste",
        modeLabel: "Download type",
        modeVideo: "Video (MP4)",
        modeAudio: "Audio only",
        qualityLabel: "Video quality",
        audioFormatLabel: "Audio format",
        playlistToggle: "Download full playlist",
        playlistCaption: "Dedicated /playlist links always download every video into a subfolder. Turn this on to also download the full list from watch links with list=.",
        saveFolderLabel: "Save folder",
        chooseFolderButton: "Choose…",
        openFolderButton: "Open folder",
        downloadButton: "Download",
        cancelButton: "Cancel",
        engineSection: "Downloader engine",
        ytdlpLabel: "yt-dlp engine",
        ffmpegLabel: "ffmpeg (MP3 & 4K merge)",
        installEngineButton: "Install yt-dlp",
        updateEngineButton: "Update yt-dlp",
        recentSection: "Recent downloads",
        revealButton: "Reveal in Finder",
        emptyRecent: "No downloads yet.",
        noticeCaption: "Use only for public-domain media or content you own or have permission to save. You are solely responsible for complying with applicable copyright laws and platform terms of service. yt-dlp (The Unlicense) is downloaded directly from upstream as an external CLI."
    )

    static let ko = YouTubeDownloaderStrings(
        pageTitle: "유튜브 다운로더",
        hubDescription: "유튜브 주소를 붙여넣어 영상(MP4) 또는 음성(M4A·MP3·WAV)을 Mac에 바로 다운로드합니다.",
        urlSection: "다운로드",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "붙여넣기",
        modeLabel: "다운로드 종류",
        modeVideo: "영상 (MP4)",
        modeAudio: "음성만",
        qualityLabel: "영상 화질",
        audioFormatLabel: "오디오 형식",
        playlistToggle: "재생목록 전체 다운로드",
        playlistCaption: "/playlist 주소는 자동으로 전체 영상을 번호순 폴더에 저장합니다. 이 옵션을 켜면 list=가 붙은 일반 영상 주소도 재생목록 전체를 내려받습니다.",
        saveFolderLabel: "저장 폴더",
        chooseFolderButton: "선택…",
        openFolderButton: "폴더 열기",
        downloadButton: "다운로드",
        cancelButton: "취소",
        engineSection: "다운로드 엔진",
        ytdlpLabel: "yt-dlp 엔진",
        ffmpegLabel: "ffmpeg (MP3 변환 · 4K 병합)",
        installEngineButton: "yt-dlp 자동 설치",
        updateEngineButton: "yt-dlp 업데이트",
        recentSection: "최근 다운로드",
        revealButton: "Finder에서 보기",
        emptyRecent: "아직 다운로드한 항목이 없습니다.",
        noticeCaption: "저작권이 없는 공개 자료나 본인이 권리·허락을 보유한 콘텐츠의 개인적 용도로만 사용해 주세요. 저작권법 및 플랫폼 이용약관 준수 책임은 사용자에게 있습니다. yt-dlp(The Unlicense)는 외부 CLI 도구로 직접 설치·실행됩니다."
    )

    static let ja = YouTubeDownloaderStrings(
        pageTitle: "YouTube ダウンローダー",
        hubDescription: "YouTube の URL を貼り付けて動画（MP4）や音声（M4A・MP3・WAV）を保存します。",
        urlSection: "ダウンロード",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "貼り付け",
        modeLabel: "形式",
        modeVideo: "動画 (MP4)",
        modeAudio: "音声のみ",
        qualityLabel: "画質",
        audioFormatLabel: "音声形式",
        playlistToggle: "再生リスト全体をダウンロード",
        playlistCaption: "既定ではオフで、単一動画のみを保存します。",
        saveFolderLabel: "保存先フォルダ",
        chooseFolderButton: "選択…",
        openFolderButton: "フォルダを開く",
        downloadButton: "ダウンロード",
        cancelButton: "キャンセル",
        engineSection: "ダウンロードエンジン",
        ytdlpLabel: "yt-dlp エンジン",
        ffmpegLabel: "ffmpeg（MP3 変換・4K 結合）",
        installEngineButton: "yt-dlp をインストール",
        updateEngineButton: "yt-dlp を更新",
        recentSection: "最近のダウンロード",
        revealButton: "Finder で表示",
        emptyRecent: "ダウンロード履歴はありません。",
        noticeCaption: "権利を有するか許可されたコンテンツのみをダウンロードしてください。"
    )

    static let zhHans = YouTubeDownloaderStrings(
        pageTitle: "YouTube 下载器",
        hubDescription: "粘贴 YouTube 链接，直接下载视频（MP4）或音频（M4A、MP3、WAV）。",
        urlSection: "下载",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "粘贴",
        modeLabel: "下载类型",
        modeVideo: "视频 (MP4)",
        modeAudio: "仅音频",
        qualityLabel: "视频清晰度",
        audioFormatLabel: "音频格式",
        playlistToggle: "下载整个播放列表",
        playlistCaption: "默认关闭，仅下载当前单个视频。",
        saveFolderLabel: "保存文件夹",
        chooseFolderButton: "选择…",
        openFolderButton: "打开文件夹",
        downloadButton: "下载",
        cancelButton: "取消",
        engineSection: "下载引擎",
        ytdlpLabel: "yt-dlp 引擎",
        ffmpegLabel: "ffmpeg（MP3 转换与 4K 合并）",
        installEngineButton: "安装 yt-dlp",
        updateEngineButton: "更新 yt-dlp",
        recentSection: "最近下载",
        revealButton: "在访达中显示",
        emptyRecent: "暂无下载记录。",
        noticeCaption: "请仅下载您拥有权限或获准保存的内容。"
    )

    static let zhTW = YouTubeDownloaderStrings(
        pageTitle: "YouTube 下載器",
        hubDescription: "貼上 YouTube 連結，直接下載影片（MP4）或音訊（M4A、MP3、WAV）。",
        urlSection: "下載",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "貼上",
        modeLabel: "下載類型",
        modeVideo: "影片 (MP4)",
        modeAudio: "僅音訊",
        qualityLabel: "影片畫質",
        audioFormatLabel: "音訊格式",
        playlistToggle: "下載整個播放清單",
        playlistCaption: "預設關閉，僅下載單一影片。",
        saveFolderLabel: "儲存資料夾",
        chooseFolderButton: "選擇…",
        openFolderButton: "開啟資料夾",
        downloadButton: "下載",
        cancelButton: "取消",
        engineSection: "下載引擎",
        ytdlpLabel: "yt-dlp 引擎",
        ffmpegLabel: "ffmpeg（MP3 轉換與 4K 合併）",
        installEngineButton: "安裝 yt-dlp",
        updateEngineButton: "更新 yt-dlp",
        recentSection: "最近下載",
        revealButton: "在 Finder 中顯示",
        emptyRecent: "尚無下載記錄。",
        noticeCaption: "請僅下載您擁有權限或獲准儲存的內容。"
    )

    static let de = YouTubeDownloaderStrings(
        pageTitle: "YouTube-Downloader",
        hubDescription: "Füge eine YouTube-URL ein, um Video (MP4) oder Audio (M4A, MP3, WAV) herunterzuladen.",
        urlSection: "Download",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Einfügen",
        modeLabel: "Download-Typ",
        modeVideo: "Video (MP4)",
        modeAudio: "Nur Audio",
        qualityLabel: "Videoqualität",
        audioFormatLabel: "Audioformat",
        playlistToggle: "Gesamte Playlist laden",
        playlistCaption: "Standardmäßig aus, damit nur das einzelne Video geladen wird.",
        saveFolderLabel: "Zielordner",
        chooseFolderButton: "Auswählen…",
        openFolderButton: "Ordner öffnen",
        downloadButton: "Herunterladen",
        cancelButton: "Abbrechen",
        engineSection: "Download-Engine",
        ytdlpLabel: "yt-dlp-Engine",
        ffmpegLabel: "ffmpeg (MP3 & 4K-Merge)",
        installEngineButton: "yt-dlp installieren",
        updateEngineButton: "yt-dlp aktualisieren",
        recentSection: "Letzte Downloads",
        revealButton: "Im Finder zeigen",
        emptyRecent: "Noch keine Downloads.",
        noticeCaption: "Lade nur Inhalte herunter, für die du die erforderlichen Rechte besitzt."
    )

    static let es = YouTubeDownloaderStrings(
        pageTitle: "Descargador de YouTube",
        hubDescription: "Pega una URL de YouTube para descargar video (MP4) o audio (M4A, MP3, WAV).",
        urlSection: "Descarga",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Pegar",
        modeLabel: "Tipo de descarga",
        modeVideo: "Video (MP4)",
        modeAudio: "Solo audio",
        qualityLabel: "Calidad de video",
        audioFormatLabel: "Formato de audio",
        playlistToggle: "Descargar lista completa",
        playlistCaption: "Desactivado por defecto para descargar solo un video.",
        saveFolderLabel: "Carpeta de guardado",
        chooseFolderButton: "Elegir…",
        openFolderButton: "Abrir carpeta",
        downloadButton: "Descargar",
        cancelButton: "Cancelar",
        engineSection: "Motor de descarga",
        ytdlpLabel: "Motor yt-dlp",
        ffmpegLabel: "ffmpeg (MP3 y unión 4K)",
        installEngineButton: "Instalar yt-dlp",
        updateEngineButton: "Actualizar yt-dlp",
        recentSection: "Descargas recientes",
        revealButton: "Mostrar en Finder",
        emptyRecent: "Aún no hay descargas.",
        noticeCaption: "Descarga solo contenido propio o con permiso para guardarlo."
    )

    static let fr = YouTubeDownloaderStrings(
        pageTitle: "Téléchargeur YouTube",
        hubDescription: "Collez une URL YouTube pour télécharger la vidéo (MP4) ou l’audio (M4A, MP3, WAV).",
        urlSection: "Téléchargement",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Coller",
        modeLabel: "Type de téléchargement",
        modeVideo: "Vidéo (MP4)",
        modeAudio: "Audio uniquement",
        qualityLabel: "Qualité vidéo",
        audioFormatLabel: "Format audio",
        playlistToggle: "Télécharger toute la playlist",
        playlistCaption: "Désactivé par défaut pour ne télécharger qu’une seule vidéo.",
        saveFolderLabel: "Dossier de destination",
        chooseFolderButton: "Choisir…",
        openFolderButton: "Ouvrir le dossier",
        downloadButton: "Télécharger",
        cancelButton: "Annuler",
        engineSection: "Moteur de téléchargement",
        ytdlpLabel: "Moteur yt-dlp",
        ffmpegLabel: "ffmpeg (MP3 et fusion 4K)",
        installEngineButton: "Installer yt-dlp",
        updateEngineButton: "Mettre à jour yt-dlp",
        recentSection: "Téléchargements récents",
        revealButton: "Afficher dans le Finder",
        emptyRecent: "Aucun téléchargement pour l’instant.",
        noticeCaption: "Ne téléchargez que du contenu dont vous détenez les droits ou l’autorisation."
    )

    static let it = YouTubeDownloaderStrings(
        pageTitle: "Downloader YouTube",
        hubDescription: "Incolla un URL di YouTube per scaricare video (MP4) o audio (M4A, MP3, WAV).",
        urlSection: "Download",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Incolla",
        modeLabel: "Tipo di download",
        modeVideo: "Video (MP4)",
        modeAudio: "Solo audio",
        qualityLabel: "Qualità video",
        audioFormatLabel: "Formato audio",
        playlistToggle: "Scarica l’intera playlist",
        playlistCaption: "Disattivato per impostazione predefinita per scaricare un solo video.",
        saveFolderLabel: "Cartella di salvataggio",
        chooseFolderButton: "Scegli…",
        openFolderButton: "Apri cartella",
        downloadButton: "Scarica",
        cancelButton: "Annulla",
        engineSection: "Motore di download",
        ytdlpLabel: "Motore yt-dlp",
        ffmpegLabel: "ffmpeg (MP3 e unione 4K)",
        installEngineButton: "Installa yt-dlp",
        updateEngineButton: "Aggiorna yt-dlp",
        recentSection: "Download recenti",
        revealButton: "Mostra nel Finder",
        emptyRecent: "Nessun download ancora.",
        noticeCaption: "Scarica solo contenuti di tua proprietà o per cui hai autorizzazione."
    )

    static let ptBR = YouTubeDownloaderStrings(
        pageTitle: "Downloader do YouTube",
        hubDescription: "Cole um link do YouTube para baixar vídeo (MP4) ou áudio (M4A, MP3, WAV).",
        urlSection: "Download",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Colar",
        modeLabel: "Tipo de download",
        modeVideo: "Vídeo (MP4)",
        modeAudio: "Apenas áudio",
        qualityLabel: "Qualidade do vídeo",
        audioFormatLabel: "Formato de áudio",
        playlistToggle: "Baixar playlist inteira",
        playlistCaption: "Desativado por padrão para baixar apenas um vídeo.",
        saveFolderLabel: "Pasta de destino",
        chooseFolderButton: "Escolher…",
        openFolderButton: "Abrir pasta",
        downloadButton: "Baixar",
        cancelButton: "Cancelar",
        engineSection: "Motor de download",
        ytdlpLabel: "Motor yt-dlp",
        ffmpegLabel: "ffmpeg (MP3 e junção 4K)",
        installEngineButton: "Instalar yt-dlp",
        updateEngineButton: "Atualizar yt-dlp",
        recentSection: "Downloads recentes",
        revealButton: "Mostrar no Finder",
        emptyRecent: "Nenhum download ainda.",
        noticeCaption: "Baixe apenas conteúdo próprio ou com permissão para salvar."
    )

    static let ru = YouTubeDownloaderStrings(
        pageTitle: "Загрузчик YouTube",
        hubDescription: "Вставьте ссылку YouTube для загрузки видео (MP4) или аудио (M4A, MP3, WAV).",
        urlSection: "Загрузка",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Вставить",
        modeLabel: "Тип загрузки",
        modeVideo: "Видео (MP4)",
        modeAudio: "Только аудио",
        qualityLabel: "Качество видео",
        audioFormatLabel: "Формат аудио",
        playlistToggle: "Загружать весь плейлист",
        playlistCaption: "По умолчанию выключено, чтобы скачивать только одно видео.",
        saveFolderLabel: "Папка сохранения",
        chooseFolderButton: "Выбрать…",
        openFolderButton: "Открыть папку",
        downloadButton: "Скачать",
        cancelButton: "Отмена",
        engineSection: "Движок загрузки",
        ytdlpLabel: "Движок yt-dlp",
        ffmpegLabel: "ffmpeg (MP3 и сборка 4K)",
        installEngineButton: "Установить yt-dlp",
        updateEngineButton: "Обновить yt-dlp",
        recentSection: "Недавние загрузки",
        revealButton: "Показать в Finder",
        emptyRecent: "Загрузок пока нет.",
        noticeCaption: "Загружайте только контент, на сохранение которого у вас есть права."
    )

    static let sk = YouTubeDownloaderStrings(
        pageTitle: "Sťahovač YouTube",
        hubDescription: "Vložte URL z YouTube na stiahnutie videa (MP4) alebo zvuku (M4A, MP3, WAV).",
        urlSection: "Sťahovanie",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Vložiť",
        modeLabel: "Typ sťahovania",
        modeVideo: "Video (MP4)",
        modeAudio: "Len zvuk",
        qualityLabel: "Kvalita videa",
        audioFormatLabel: "Formát zvuku",
        playlistToggle: "Stiahnuť celý playlist",
        playlistCaption: "Predvolene vypnuté, stiahne sa len jedno video.",
        saveFolderLabel: "Priečinok uloženia",
        chooseFolderButton: "Vybrať…",
        openFolderButton: "Otvoriť priečinok",
        downloadButton: "Stiahnuť",
        cancelButton: "Zrušiť",
        engineSection: "Motor sťahovania",
        ytdlpLabel: "Motor yt-dlp",
        ffmpegLabel: "ffmpeg (MP3 a zlúčenie 4K)",
        installEngineButton: "Inštalovať yt-dlp",
        updateEngineButton: "Aktualizovať yt-dlp",
        recentSection: "Nedávne sťahovania",
        revealButton: "Zobraziť vo Finderi",
        emptyRecent: "Zatiaľ žiadne sťahovania.",
        noticeCaption: "Sťahujte len obsah, ku ktorému máte práva alebo povolenie."
    )

    static let tr = YouTubeDownloaderStrings(
        pageTitle: "YouTube İndirici",
        hubDescription: "Video (MP4) veya ses (M4A, MP3, WAV) indirmek için bir YouTube bağlantısı yapıştırın.",
        urlSection: "İndir",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Yapıştır",
        modeLabel: "İndirme türü",
        modeVideo: "Video (MP4)",
        modeAudio: "Yalnızca ses",
        qualityLabel: "Video kalitesi",
        audioFormatLabel: "Ses biçimi",
        playlistToggle: "Tüm oynatma listesini indir",
        playlistCaption: "Varsayılan olarak kapalıdır, yalnızca tek videoyu indirir.",
        saveFolderLabel: "Kayıt klasörü",
        chooseFolderButton: "Seç…",
        openFolderButton: "Klasörü aç",
        downloadButton: "İndir",
        cancelButton: "İptal",
        engineSection: "İndirme motoru",
        ytdlpLabel: "yt-dlp motoru",
        ffmpegLabel: "ffmpeg (MP3 ve 4K birleştirme)",
        installEngineButton: "yt-dlp kur",
        updateEngineButton: "yt-dlp güncelle",
        recentSection: "Son indirmeler",
        revealButton: "Finder’da göster",
        emptyRecent: "Henüz indirme yok.",
        noticeCaption: "Yalnızca haklarına veya iznine sahip olduğunuz içerikleri indirin."
    )

    static let uk = YouTubeDownloaderStrings(
        pageTitle: "Завантажувач YouTube",
        hubDescription: "Вставте посилання YouTube для завантаження відео (MP4) або аудіо (M4A, MP3, WAV).",
        urlSection: "Завантаження",
        urlPlaceholder: "https://www.youtube.com/watch?v=...",
        pasteButton: "Вставити",
        modeLabel: "Тип завантаження",
        modeVideo: "Відео (MP4)",
        modeAudio: "Лише аудіо",
        qualityLabel: "Якість відео",
        audioFormatLabel: "Формат аудіо",
        playlistToggle: "Завантажити весь плейлист",
        playlistCaption: "Типово вимкнено, щоб завантажувати лише одне відео.",
        saveFolderLabel: "Папка збереження",
        chooseFolderButton: "Вибрати…",
        openFolderButton: "Відкрити папку",
        downloadButton: "Завантажити",
        cancelButton: "Скасувати",
        engineSection: "Рушій завантаження",
        ytdlpLabel: "Рушій yt-dlp",
        ffmpegLabel: "ffmpeg (MP3 і збірка 4K)",
        installEngineButton: "Встановити yt-dlp",
        updateEngineButton: "Оновити yt-dlp",
        recentSection: "Нещодавні завантаження",
        revealButton: "Показати у Finder",
        emptyRecent: "Завантажень ще немає.",
        noticeCaption: "Завантажуйте лише контент, на збереження якого маєте права."
    )
}
