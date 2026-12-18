from __future__ import annotations

from collections import deque
import platform
import threading

from PySide6.QtCore import QEasingCurve, QPropertyAnimation, QSize, Qt, QUrl, Signal, QObject
from PySide6.QtGui import QAction, QDesktopServices, QKeySequence, QShortcut
from PySide6.QtWidgets import (
    QApplication,
    QCheckBox,
    QComboBox,
    QFileDialog,
    QFrame,
    QHBoxLayout,
    QInputDialog,
    QLabel,
    QListWidget,
    QListWidgetItem,
    QMainWindow,
    QMessageBox,
    QProgressBar,
    QPushButton,
    QScrollArea,
    QSlider,
    QTextEdit,
    QVBoxLayout,
    QWidget,
)

from . import __app_name__, __author__, __version__
from .audio_devices import AudioDeviceManager
from .audio_router import CrossPlatformAudioRouter
from .caption_engine import LOOPBACK_SOURCE_ID, CaptionEngine, caption_source_options
from .chunker import TextChunker
from .feedback_guard import FeedbackGuard
from .linux_virtual_mic import LinuxVirtualMicManager
from .models import AppSettings, AudioDeviceInfo, OutputMode, QuickPhrase, VoiceInfo
from .settings_store import SettingsStore
from .transcript import CAPTION_LABEL, TranscriptEntry, default_transcript_filename, format_transcript_text
from .tts_engine import OfflineTTSEngine

APPLE_QSS = """
QMainWindow, QWidget#RootCanvas {
    background-color: #F5F5F7;
    color: #1D1D1F;
    font-family: -apple-system, "SF Pro Text", "Apple SD Gothic Neo", "Pretendard", "Malgun Gothic", "Noto Sans CJK KR", sans-serif;
    font-size: 13px;
}
QFrame#TopBar {
    background-color: #FFFFFF;
    border-bottom: 1px solid #E5E5EA;
}
QFrame#Card {
    background-color: #FFFFFF;
    border: 1px solid #E5E5EA;
    border-radius: 12px;
}
QFrame#SettingsDrawer {
    background-color: #F5F5F7;
    border-left: 1px solid #E5E5EA;
}
QLabel#SectionTitle {
    font-size: 14px;
    font-weight: 600;
    color: #1D1D1F;
}
QLabel#MutedText {
    color: #6E6E73;
    font-size: 12px;
}
QLabel#StatusPill {
    background-color: #F2F2F7;
    color: #3A3A3C;
    border: 1px solid #E5E5EA;
    border-radius: 12px;
    padding: 4px 12px;
    font-size: 12px;
}
QTextEdit {
    background-color: #FFFFFF;
    border: 1px solid #D2D2D7;
    border-radius: 10px;
    padding: 10px;
    font-size: 15px;
    color: #1D1D1F;
    selection-background-color: #007AFF;
    selection-color: #FFFFFF;
}
QTextEdit:focus {
    border: 1.5px solid #007AFF;
}
QPushButton {
    background-color: #FFFFFF;
    border: 1px solid #D2D2D7;
    border-radius: 8px;
    padding: 7px 14px;
    font-weight: 500;
    color: #1D1D1F;
}
QPushButton:hover {
    background-color: #F2F2F7;
}
QPushButton:pressed {
    background-color: #E5E5EA;
}
QPushButton:disabled {
    color: #AEAEB2;
    background-color: #F9F9FB;
    border-color: #E5E5EA;
}
QPushButton#PrimaryButton {
    background-color: #007AFF;
    border: 1px solid #007AFF;
    color: #FFFFFF;
    font-weight: 600;
    padding: 9px 18px;
}
QPushButton#PrimaryButton:hover {
    background-color: #0066D6;
    border-color: #0066D6;
}
QPushButton#PrimaryButton:disabled {
    background-color: #A2CFFE;
    border-color: #A2CFFE;
    color: #FFFFFF;
}
QPushButton#DangerButton {
    color: #FF3B30;
    border-color: #F5C2C0;
}
QPushButton#DangerButton:hover {
    background-color: #FFF2F1;
}
QPushButton#PillButton {
    border-radius: 14px;
    padding: 5px 12px;
    font-size: 12px;
}
QComboBox {
    background-color: #FFFFFF;
    border: 1px solid #D2D2D7;
    border-radius: 8px;
    padding: 5px 10px;
    min-height: 24px;
}
QListWidget {
    background-color: #FFFFFF;
    border: 1px solid #E5E5EA;
    border-radius: 10px;
    padding: 4px;
}
QListWidget::item {
    padding: 6px 8px;
    border-radius: 6px;
}
QListWidget::item:selected {
    background-color: #E8F2FF;
    color: #007AFF;
}
QProgressBar {
    background-color: #E5E5EA;
    border: none;
    border-radius: 4px;
    height: 7px;
    text-align: center;
}
QProgressBar::chunk {
    background-color: #34C759;
    border-radius: 4px;
}
QSlider::groove:horizontal {
    height: 4px;
    background: #D2D2D7;
    border-radius: 2px;
}
QSlider::sub-page:horizontal {
    background: #007AFF;
    border-radius: 2px;
}
QSlider::handle:horizontal {
    background: #FFFFFF;
    border: 1px solid #C7C7CC;
    width: 16px;
    height: 16px;
    margin: -6px 0;
    border-radius: 8px;
}
"""


class BridgeSignals(QObject):
    status_changed = Signal(str)
    tts_level_changed = Signal(int)
    mic_level_changed = Signal(int)
    playback_error = Signal(str)
    queue_updated = Signal()
    caption_partial = Signal(str)
    caption_final = Signal(str)
    caption_level = Signal(int)
    caption_error = Signal(str)


class CallSpeakWindow(QMainWindow):
    COMPACT_WIDTH = 390
    SETTINGS_WIDTH = 380
    DEFAULT_HEIGHT = 640

    def __init__(self) -> None:
        super().__init__()
        self.setWindowTitle(f"{__app_name__} — 범용 통화 지원 음성 읽기")
        self.resize(self.COMPACT_WIDTH, self.DEFAULT_HEIGHT)
        self.setMinimumSize(340, 540)

        self.store = SettingsStore()
        self.settings: AppSettings = self.store.load_settings()
        self.quick_phrases: list[QuickPhrase] = self.store.load_quick_phrases()

        self.linux_mic = LinuxVirtualMicManager()
        if self.linux_mic.is_supported():
            self.linux_mic.ensure_virtual_mic()

        self.device_manager = AudioDeviceManager()
        self.tts_engine = OfflineTTSEngine()
        self.router = CrossPlatformAudioRouter()
        self.signals = BridgeSignals()

        self.devices: list[AudioDeviceInfo] = []
        self.voices: list[VoiceInfo] = []
        self.queue: deque[tuple[str, OutputMode]] = deque()
        self.session_transcript: list[TranscriptEntry] = []
        self._is_playing = False
        self._is_paused = False
        self._settings_expanded = False
        self._loading_ui = True

        self.caption_engine = CaptionEngine(
            on_partial=self.signals.caption_partial.emit,
            on_final=self.signals.caption_final.emit,
            on_level=lambda lv: self.signals.caption_level.emit(int(lv * 100)),
            on_error=self.signals.caption_error.emit,
        )

        self.router.on_tts_level = lambda lv: self.signals.tts_level_changed.emit(int(lv * 100))
        self.router.on_mic_level = lambda lv: self.signals.mic_level_changed.emit(int(lv * 100))

        self._build_ui()
        self._wire_signals()
        self._setup_shortcuts()
        self.refresh_devices_and_voices()
        self._loading_ui = False

    def _build_ui(self) -> None:
        root = QWidget(objectName="RootCanvas")
        self.setCentralWidget(root)
        outer = QVBoxLayout(root)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        # --- Apple-style Top Bar ---
        top_bar = QFrame(objectName="TopBar")
        top_layout = QHBoxLayout(top_bar)
        top_layout.setContentsMargins(16, 10, 16, 10)
        top_layout.setSpacing(10)

        self.status_label = QLabel("대기 중")
        self.status_label.setStyleSheet("font-weight: 600; font-size: 13px;")
        top_layout.addWidget(self.status_label)
        top_layout.addStretch()

        self.conn_pill = QLabel("연결 확인 중…", objectName="StatusPill")
        top_layout.addWidget(self.conn_pill)

        self.dial_btn = QPushButton("전화 걸기", objectName="PillButton")
        self.dial_btn.clicked.connect(self.open_quick_dial)
        top_layout.addWidget(self.dial_btn)

        self.save_log_btn = QPushButton("기록 저장", objectName="PillButton")
        self.save_log_btn.clicked.connect(self.save_session_transcript)
        top_layout.addWidget(self.save_log_btn)

        self.refresh_btn = QPushButton("새로고침", objectName="PillButton")
        self.refresh_btn.clicked.connect(self.refresh_devices_and_voices)
        top_layout.addWidget(self.refresh_btn)

        self.settings_toggle_btn = QPushButton("설정", objectName="PillButton")
        self.settings_toggle_btn.clicked.connect(self.toggle_settings_drawer)
        top_layout.addWidget(self.settings_toggle_btn)

        outer.addWidget(top_bar)

        # --- Main Body: Single-column Workspace + Collapsible Settings Drawer ---
        body = QHBoxLayout()
        body.setContentsMargins(0, 0, 0, 0)
        body.setSpacing(0)
        outer.addLayout(body, stretch=1)

        # Workspace Column
        workspace = QWidget()
        ws_layout = QVBoxLayout(workspace)
        ws_layout.setContentsMargins(18, 16, 18, 16)
        ws_layout.setSpacing(12)

        # --- Live Captions (offline, on-device) ---
        caption_card = QFrame(objectName="Card")
        cc = QVBoxLayout(caption_card)
        cc.setContentsMargins(12, 10, 12, 10)
        cc.setSpacing(6)
        cap_head = QHBoxLayout()
        self.caption_title_label = QLabel("상대방 실시간 자막", objectName="SectionTitle")
        cap_head.addWidget(self.caption_title_label)
        cap_head.addStretch()
        self.caption_toggle_btn = QPushButton("자막 시작", objectName="PillButton")
        self.caption_toggle_btn.clicked.connect(self.toggle_live_captions)
        cap_head.addWidget(self.caption_toggle_btn)
        cc.addLayout(cap_head)
        self.caption_meter = QProgressBar()
        self.caption_meter.setRange(0, 100)
        self.caption_meter.setTextVisible(False)
        self.caption_meter.setMaximumHeight(4)
        cc.addWidget(self.caption_meter)
        self.caption_live_label = QLabel("", objectName="MutedText")
        self.caption_live_label.setWordWrap(True)
        self.caption_live_label.setMinimumHeight(22)
        cc.addWidget(self.caption_live_label)
        self.caption_list = QListWidget()
        self.caption_list.setMaximumHeight(120)
        self.caption_list.setWordWrap(True)
        self.caption_list.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.caption_list.setResizeMode(QListWidget.ResizeMode.Adjust)
        cc.addWidget(self.caption_list)
        ws_layout.addWidget(caption_card)

        header_row = QHBoxLayout()
        title = QLabel("읽을 문장 입력", objectName="SectionTitle")
        self.char_count_label = QLabel("0자", objectName="MutedText")
        paste_btn = QPushButton("붙여 넣기", objectName="PillButton")
        paste_btn.clicked.connect(self.paste_clipboard)
        save_phrase_btn = QPushButton("문장 저장", objectName="PillButton")
        save_phrase_btn.clicked.connect(self.save_current_phrase)
        clear_btn = QPushButton("지우기", objectName="PillButton")
        clear_btn.clicked.connect(lambda: self.editor.clear())

        header_row.addWidget(title)
        header_row.addStretch()
        header_row.addWidget(self.char_count_label)
        header_row.addWidget(paste_btn)
        header_row.addWidget(save_phrase_btn)
        header_row.addWidget(clear_btn)
        ws_layout.addLayout(header_row)

        self.editor = QTextEdit()
        self.editor.setPlaceholderText(
            "여기에 한국어 또는 영어 문장을 입력하거나 붙여 넣으세요.\n"
            "(입력한 문장은 개인정보 보호를 위해 디스크나 외부로 저장·전송되지 않습니다.)"
        )
        self.editor.textChanged.connect(self._update_char_count)
        self._apply_editor_font_size(self.settings.font_size)
        ws_layout.addWidget(self.editor, stretch=1)

        # Primary Playback Controls
        row1 = QHBoxLayout()
        row1.setSpacing(8)
        self.speak_btn = QPushButton("읽기 시작", objectName="PrimaryButton")
        self.speak_btn.clicked.connect(lambda: self.speak_input(mode_override=None))
        self.preview_btn = QPushButton("내 스피커 미리 듣기")
        self.preview_btn.clicked.connect(lambda: self.speak_input(mode_override=OutputMode.LOCAL_PREVIEW))
        self.enqueue_btn = QPushButton("대기열 추가")
        self.enqueue_btn.clicked.connect(self.enqueue_input)
        row1.addWidget(self.speak_btn, stretch=2)
        row1.addWidget(self.preview_btn, stretch=1)
        row1.addWidget(self.enqueue_btn, stretch=1)
        ws_layout.addLayout(row1)

        row2 = QHBoxLayout()
        row2.setSpacing(8)
        self.pause_btn = QPushButton("일시 정지")
        self.pause_btn.clicked.connect(self.toggle_pause)
        self.stop_btn = QPushButton("즉시 정지", objectName="DangerButton")
        self.stop_btn.clicked.connect(self.stop_speaking)
        self.cancel_all_btn = QPushButton("전체 취소", objectName="DangerButton")
        self.cancel_all_btn.clicked.connect(self.cancel_all)
        row2.addWidget(self.pause_btn)
        row2.addWidget(self.stop_btn)
        row2.addWidget(self.cancel_all_btn)
        ws_layout.addLayout(row2)

        # Compact Level Meter + Queue
        meter_row = QHBoxLayout()
        meter_row.addWidget(QLabel("TTS 출력", objectName="MutedText"))
        self.tts_meter = QProgressBar()
        self.tts_meter.setRange(0, 100)
        self.tts_meter.setTextVisible(False)
        meter_row.addWidget(self.tts_meter, stretch=1)
        ws_layout.addLayout(meter_row)

        queue_header = QHBoxLayout()
        queue_header.addWidget(QLabel("재생 대기열", objectName="SectionTitle"))
        queue_header.addStretch()
        self.queue_count_label = QLabel("0개 대기 중", objectName="MutedText")
        queue_header.addWidget(self.queue_count_label)
        ws_layout.addLayout(queue_header)

        self.queue_list = QListWidget()
        self.queue_list.setMaximumHeight(130)
        ws_layout.addWidget(self.queue_list)

        footer = QLabel(f"{__app_name__} v{__version__} · 개발자: {__author__}", objectName="MutedText")
        footer.setAlignment(Qt.AlignmentFlag.AlignRight)
        ws_layout.addWidget(footer)

        body.addWidget(workspace, stretch=1)

        # --- Expandable Settings Drawer (Hidden by default) ---
        self.settings_drawer = QFrame(objectName="SettingsDrawer")
        self.settings_drawer.setFixedWidth(self.SETTINGS_WIDTH)
        self.settings_drawer.setVisible(False)

        drawer_outer = QVBoxLayout(self.settings_drawer)
        drawer_outer.setContentsMargins(0, 0, 0, 0)
        drawer_outer.setSpacing(0)

        drawer_head = QFrame(objectName="TopBar")
        dh_layout = QHBoxLayout(drawer_head)
        dh_layout.setContentsMargins(16, 10, 16, 10)
        dh_layout.addWidget(QLabel("설정", objectName="SectionTitle"))
        dh_layout.addStretch()
        close_btn = QPushButton("접기", objectName="PillButton")
        close_btn.clicked.connect(self.toggle_settings_drawer)
        dh_layout.addWidget(close_btn)
        drawer_outer.addWidget(drawer_head)

        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        drawer_content = QWidget()
        dc_layout = QVBoxLayout(drawer_content)
        dc_layout.setContentsMargins(16, 16, 16, 16)
        dc_layout.setSpacing(14)

        # Card 0: Display, Language & Font Size
        display_card = QFrame(objectName="Card")
        dfc = QVBoxLayout(display_card)
        dfc.setContentsMargins(14, 14, 14, 14)
        dfc.setSpacing(8)
        dfc.addWidget(QLabel("화면 · 언어 · 글씨 크기 (Language & Text)", objectName="SectionTitle"))
        self.lang_combo = QComboBox()
        self.lang_combo.addItem("한국어 (Korean)", "ko")
        self.lang_combo.addItem("English", "en")
        l_idx = self.lang_combo.findData(self.settings.app_language)
        if l_idx >= 0:
            self.lang_combo.setCurrentIndex(l_idx)
        self.lang_combo.currentIndexChanged.connect(self._on_settings_changed)
        dfc.addWidget(self.lang_combo)

        self.font_size_combo = QComboBox()
        for label, pt in (("작게 (14pt)", 14), ("보통 (16pt)", 16), ("크게 (20pt)", 20), ("아주 크게 (24pt)", 24)):
            self.font_size_combo.addItem(label, pt)
        idx = self.font_size_combo.findData(self.settings.font_size)
        if idx >= 0:
            self.font_size_combo.setCurrentIndex(idx)
        self.font_size_combo.currentIndexChanged.connect(self._on_settings_changed)
        dfc.addWidget(self.font_size_combo)
        dc_layout.addWidget(display_card)

        # Card 1: Voice Settings
        voice_card = QFrame(objectName="Card")
        vc = QVBoxLayout(voice_card)
        vc.setContentsMargins(14, 14, 14, 14)
        vc.setSpacing(10)
        vc.addWidget(QLabel("음성 및 읽기 설정 (로컬 오프라인)", objectName="SectionTitle"))

        self.voice_combo = QComboBox()
        self.voice_combo.currentIndexChanged.connect(self._on_settings_changed)
        vc.addWidget(self.voice_combo)

        self.rate_label = QLabel(f"읽기 속도: {self.settings.rate_multiplier:.2f}x", objectName="MutedText")
        vc.addWidget(self.rate_label)
        self.rate_slider = QSlider(Qt.Orientation.Horizontal)
        self.rate_slider.setRange(60, 160)
        self.rate_slider.setValue(int(round(self.settings.rate_multiplier * 100)))
        self.rate_slider.valueChanged.connect(self._on_settings_changed)
        vc.addWidget(self.rate_slider)

        self.vol_label = QLabel(f"TTS 음량: {int(round(self.settings.tts_volume * 100))}%", objectName="MutedText")
        vc.addWidget(self.vol_label)
        self.vol_slider = QSlider(Qt.Orientation.Horizontal)
        self.vol_slider.setRange(0, 100)
        self.vol_slider.setValue(int(round(self.settings.tts_volume * 100)))
        self.vol_slider.valueChanged.connect(self._on_settings_changed)
        vc.addWidget(self.vol_slider)
        dc_layout.addWidget(voice_card)

        # Card 2: Audio Routing
        route_card = QFrame(objectName="Card")
        rc = QVBoxLayout(route_card)
        rc.setContentsMargins(14, 14, 14, 14)
        rc.setSpacing(10)
        rc.addWidget(QLabel("통화 오디오 라우팅", objectName="SectionTitle"))

        self.mode_combo = QComboBox()
        for mode in OutputMode:
            self.mode_combo.addItem(mode.title, mode)
        self.mode_combo.setCurrentIndex(list(OutputMode).index(self.settings.output_mode))
        self.mode_combo.currentIndexChanged.connect(self._on_settings_changed)
        rc.addWidget(self.mode_combo)

        rc.addWidget(QLabel("가상 오디오 출력 장치 (통화 전달용)", objectName="MutedText"))
        self.virtual_dev_combo = QComboBox()
        self.virtual_dev_combo.currentIndexChanged.connect(self._on_settings_changed)
        rc.addWidget(self.virtual_dev_combo)

        rc.addWidget(QLabel("내 스피커/헤드폰 (미리 듣기·모니터링)", objectName="MutedText"))
        self.monitor_dev_combo = QComboBox()
        self.monitor_dev_combo.currentIndexChanged.connect(self._on_settings_changed)
        rc.addWidget(self.monitor_dev_combo)

        self.monitor_check = QCheckBox("내게도 들려주기 (모니터링)")
        self.monitor_check.setChecked(self.settings.enable_monitoring)
        self.monitor_check.toggled.connect(self._on_settings_changed)
        rc.addWidget(self.monitor_check)

        rc.addWidget(QLabel("실제 물리 마이크 (혼합 모드용)", objectName="MutedText"))
        self.mic_dev_combo = QComboBox()
        self.mic_dev_combo.currentIndexChanged.connect(self._on_settings_changed)
        rc.addWidget(self.mic_dev_combo)

        rc.addWidget(QLabel("실시간 자막 음성 입력 (상대방 소리)", objectName="MutedText"))
        self.caption_source_combo = QComboBox()
        self.caption_source_combo.currentIndexChanged.connect(self._on_settings_changed)
        rc.addWidget(self.caption_source_combo)

        self.guard_label = QLabel("", objectName="MutedText")
        self.guard_label.setWordWrap(True)
        rc.addWidget(self.guard_label)
        dc_layout.addWidget(route_card)

        # Card 3: Quick Phrases
        phrase_card = QFrame(objectName="Card")
        pc = QVBoxLayout(phrase_card)
        pc.setContentsMargins(14, 14, 14, 14)
        pc.setSpacing(8)
        pc.addWidget(QLabel("자주 쓰는 문장 (더블 클릭으로 즉시 읽기)", objectName="SectionTitle"))
        self.phrase_list = QListWidget()
        self.phrase_list.setMaximumHeight(160)
        self.phrase_list.itemDoubleClicked.connect(self._speak_selected_phrase)
        pc.addWidget(self.phrase_list)

        del_phrase_btn = QPushButton("선택 문장 삭제", objectName="DangerButton")
        del_phrase_btn.clicked.connect(self._delete_selected_phrase)
        pc.addWidget(del_phrase_btn)
        dc_layout.addWidget(phrase_card)

        # Card 4: Support / Sponsorship
        support_card = QFrame(objectName="Card")
        sc = QVBoxLayout(support_card)
        sc.setContentsMargins(14, 14, 14, 14)
        sc.setSpacing(8)
        self.support_title_label = QLabel("개발자 후원 및 응원", objectName="SectionTitle")
        sc.addWidget(self.support_title_label)
        self.support_desc_label = QLabel(
            "후원은 CallSpeak의 지속적인 유지보수와 접근성 기능 개선에 큰 힘이 됩니다.",
            objectName="MutedText",
        )
        self.support_desc_label.setWordWrap(True)
        sc.addWidget(self.support_desc_label)

        self.sponsor_github_btn = QPushButton("GitHub Sponsors로 후원하기")
        self.sponsor_github_btn.setToolTip("https://github.com/sponsors/samheuk7")
        self.sponsor_github_btn.clicked.connect(
            lambda: QDesktopServices.openUrl(QUrl("https://github.com/sponsors/samheuk7"))
        )
        sc.addWidget(self.sponsor_github_btn)

        self.sponsor_coffee_btn = QPushButton("Buy Me a Coffee로 커피 한 잔 후원")
        self.sponsor_coffee_btn.setToolTip("https://buymeacoffee.com/sanbeom")
        self.sponsor_coffee_btn.clicked.connect(
            lambda: QDesktopServices.openUrl(QUrl("https://buymeacoffee.com/sanbeom"))
        )
        sc.addWidget(self.sponsor_coffee_btn)
        dc_layout.addWidget(support_card)
        dc_layout.addStretch()

        scroll.setWidget(drawer_content)
        drawer_outer.addWidget(scroll, stretch=1)
        body.addWidget(self.settings_drawer)

        self._render_phrases()

    def _wire_signals(self) -> None:
        self.signals.status_changed.connect(self.status_label.setText)
        self.signals.tts_level_changed.connect(self.tts_meter.setValue)
        self.signals.playback_error.connect(lambda msg: QMessageBox.warning(self, __app_name__, msg))
        self.signals.queue_updated.connect(self._render_queue)
        self.signals.caption_partial.connect(self._on_caption_partial)
        self.signals.caption_final.connect(self._on_caption_final)
        self.signals.caption_level.connect(self.caption_meter.setValue)
        self.signals.caption_error.connect(self._on_caption_error)

    def _setup_shortcuts(self) -> None:
        QShortcut(QKeySequence("Ctrl+Return"), self, activated=lambda: self.speak_input(None))
        QShortcut(QKeySequence("Ctrl+Alt+Return"), self, activated=lambda: self.speak_input(OutputMode.LOCAL_PREVIEW))
        QShortcut(QKeySequence("Ctrl+Shift+Return"), self, activated=self.enqueue_input)
        QShortcut(QKeySequence("Ctrl+P"), self, activated=self.toggle_pause)
        QShortcut(QKeySequence("Ctrl+."), self, activated=self.stop_speaking)
        QShortcut(QKeySequence("Ctrl+R"), self, activated=self.refresh_devices_and_voices)
        QShortcut(QKeySequence("Ctrl+,"), self, activated=self.toggle_settings_drawer)
        QShortcut(QKeySequence("Ctrl+D"), self, activated=self.open_quick_dial)
        QShortcut(QKeySequence("Ctrl+S"), self, activated=self.save_session_transcript)

    def save_session_transcript(self) -> None:
        if not self.session_transcript:
            QMessageBox.information(self, __app_name__, "저장할 통화 발화 기록이 아직 없습니다.")
            return
        path, _ = QFileDialog.getSaveFileName(
            self,
            "통화 내용 텍스트 저장",
            default_transcript_filename(),
            "Text Files (*.txt);;All Files (*)",
        )
        if not path:
            return
        try:
            content = format_transcript_text(self.session_transcript)
            with open(path, "w", encoding="utf-8") as f:
                f.write(content)
            reply = QMessageBox.question(
                self,
                __app_name__,
                f"통화 내용을 저장했습니다.\n({path})\n\n다음 통화를 위해 현재 기록을 비울까요?",
            )
            if reply == QMessageBox.StandardButton.Yes:
                self.session_transcript.clear()
                self.save_log_btn.setText("기록 저장")
        except Exception as exc:
            QMessageBox.warning(self, __app_name__, f"저장 실패: {exc}")

    def open_quick_dial(self) -> None:
        raw, ok = QInputDialog.getText(self, "전화 걸기", "전화번호 입력 (예: 010-1234-5678):")
        if not ok:
            return
        cleaned = "".join(ch for idx, ch in enumerate(raw.strip()) if ch in "0123456789*#" or (ch == "+" and idx == 0))
        if len(cleaned) < 2:
            QMessageBox.warning(self, __app_name__, "올바른 전화번호를 입력해 주세요.")
            return
        QDesktopServices.openUrl(QUrl(f"tel:{cleaned}"))

    def toggle_settings_drawer(self) -> None:
        self._settings_expanded = not self._settings_expanded
        self.settings_drawer.setVisible(self._settings_expanded)
        self.settings_toggle_btn.setText("설정 닫기" if self._settings_expanded else "설정")

        cur = self.size()
        target_w = (
            cur.width() + self.SETTINGS_WIDTH
            if self._settings_expanded
            else max(self.COMPACT_WIDTH, cur.width() - self.SETTINGS_WIDTH)
        )
        self.resize(QSize(target_w, cur.height()))

    def refresh_devices_and_voices(self) -> None:
        self._loading_ui = True
        self.devices = self.device_manager.fetch_devices()
        self.voices = self.tts_engine.list_voices()

        self.voice_combo.clear()
        for v in self.voices:
            self.voice_combo.addItem(v.display_title, v.id)
        if self.settings.selected_voice_id:
            idx = self.voice_combo.findData(self.settings.selected_voice_id)
            if idx >= 0:
                self.voice_combo.setCurrentIndex(idx)

        self.virtual_dev_combo.clear()
        virtuals = [d for d in self.devices if d.is_virtual and d.can_output]
        for d in virtuals:
            self.virtual_dev_combo.addItem(f"{d.name} ({d.hostapi})", d.name)

        self.monitor_dev_combo.clear()
        physical_outs = [d for d in self.devices if not d.is_virtual and d.can_output]
        for d in physical_outs:
            tag = " [기본]" if d.is_default_output else ""
            self.monitor_dev_combo.addItem(f"{d.name}{tag}", d.name)

        self.mic_dev_combo.clear()
        physical_ins = [d for d in self.devices if not d.is_virtual and d.can_input]
        for d in physical_ins:
            tag = " [기본]" if d.is_default_input else ""
            self.mic_dev_combo.addItem(f"{d.name}{tag}", d.name)

        self.caption_source_combo.clear()
        input_names = [d.name for d in self.devices if d.can_input]
        for opt in caption_source_options(input_names):
            self.caption_source_combo.addItem(opt.title, opt.id)

        self._restore_combo(self.virtual_dev_combo, self.settings.virtual_output_device_name)
        self._restore_combo(self.caption_source_combo, self.settings.caption_source_id)
        self._restore_combo(self.monitor_dev_combo, self.settings.monitor_output_device_name)
        self._restore_combo(self.mic_dev_combo, self.settings.microphone_input_device_name)
        self._loading_ui = False
        self._on_settings_changed()

    @staticmethod
    def _restore_combo(combo: QComboBox, value: str | None) -> None:
        if value:
            idx = combo.findData(value)
            if idx >= 0:
                combo.setCurrentIndex(idx)

    def _selected_device(self, name: str | None, *, require_output: bool = False, require_input: bool = False) -> AudioDeviceInfo | None:
        if not name:
            return None
        for d in self.devices:
            if d.name == name:
                if require_output and not d.can_output:
                    continue
                if require_input and not d.can_input:
                    continue
                return d
        return None

    def _on_settings_changed(self) -> None:
        if self._loading_ui:
            return
        self.settings.output_mode = OutputMode(self.mode_combo.currentData() or OutputMode.LOCAL_PREVIEW)
        self.settings.selected_voice_id = self.voice_combo.currentData()
        self.settings.rate_multiplier = self.rate_slider.value() / 100.0
        self.settings.tts_volume = self.vol_slider.value() / 100.0
        self.settings.enable_monitoring = self.monitor_check.isChecked()
        self.settings.virtual_output_device_name = self.virtual_dev_combo.currentData()
        self.settings.monitor_output_device_name = self.monitor_dev_combo.currentData()
        self.settings.microphone_input_device_name = self.mic_dev_combo.currentData()
        self.settings.caption_source_id = self.caption_source_combo.currentData()
        self.settings.font_size = int(self.font_size_combo.currentData() or 16)
        self.settings.app_language = str(self.lang_combo.currentData() or "ko")
        self._apply_editor_font_size(self.settings.font_size)
        self._apply_language_labels()

        self.rate_label.setText(f"읽기 속도: {self.settings.rate_multiplier:.2f}x")
        self.vol_label.setText(f"TTS 음량: {int(round(self.settings.tts_volume * 100))}%")
        self.speak_btn.setText("통화로 읽기" if self.settings.output_mode.sends_to_call else "읽기 시작")

        self.router.set_volumes(self.settings.tts_volume, self.settings.mic_volume)
        self.store.save_settings(self.settings)

        vdev = self._selected_device(self.settings.virtual_output_device_name, require_output=True)
        mdev = self._selected_device(self.settings.monitor_output_device_name, require_output=True)
        mic = self._selected_device(self.settings.microphone_input_device_name, require_input=True)
        guard = FeedbackGuard.validate(
            self.settings.output_mode, vdev, mdev, mic, self.settings.enable_monitoring
        )
        if guard.is_blocked:
            self.guard_label.setStyleSheet("color: #FF3B30; font-size: 12px;")
            self.guard_label.setText(f"차단됨: {guard.blocking_reason}")
            self.conn_pill.setText(f"● 설정 필요 · {self.settings.output_mode.title}")
        elif guard.warnings:
            self.guard_label.setStyleSheet("color: #FF9500; font-size: 12px;")
            self.guard_label.setText("\n".join(guard.warnings))
            self.conn_pill.setText(f"● 주의 · {vdev.name if vdev else self.settings.output_mode.title}")
        else:
            self.guard_label.setStyleSheet("color: #34C759; font-size: 12px;")
            self.guard_label.setText("오디오 루프 안전 확인됨")
            target = vdev.name if self.settings.output_mode.sends_to_call and vdev else (mdev.name if mdev else "출력 장치 없음")
            self.conn_pill.setText(f"● {self.settings.output_mode.title} · {target}")

    def _apply_language_labels(self) -> None:
        is_en = self.settings.app_language == "en"
        self.dial_btn.setText("Dial" if is_en else "전화 걸기")
        self.refresh_btn.setText("Refresh" if is_en else "새로고침")
        self.settings_toggle_btn.setText(
            ("Close" if self._settings_expanded else "Settings")
            if is_en
            else ("설정 닫기" if self._settings_expanded else "설정")
        )
        self.preview_btn.setText("Local Preview" if is_en else "내 스피커 미리 듣기")
        self.enqueue_btn.setText("Add to Queue" if is_en else "대기열 추가")
        self.stop_btn.setText("Stop" if is_en else "즉시 정지")
        self.cancel_all_btn.setText("Cancel All" if is_en else "전체 취소")
        self.caption_title_label.setText("Live Captions (Caller)" if is_en else "상대방 실시간 자막")
        self._update_caption_button()
        count = len(self.session_transcript)
        if is_en:
            self.save_log_btn.setText(f"Log ({count})" if count else "Log")
            self.speak_btn.setText("Speak to Call" if self.settings.output_mode.sends_to_call else "Speak")
            self.support_title_label.setText("Support CallSpeak")
            self.support_desc_label.setText(
                "Your sponsorship directly supports ongoing development and accessibility improvements."
            )
            self.sponsor_github_btn.setText("Sponsor on GitHub")
            self.sponsor_coffee_btn.setText("Buy Me a Coffee")
        else:
            self.save_log_btn.setText(f"기록 저장 ({count})" if count else "기록 저장")
            self.speak_btn.setText("통화로 읽기" if self.settings.output_mode.sends_to_call else "읽기 시작")
            self.support_title_label.setText("개발자 후원 및 응원")
            self.support_desc_label.setText(
                "후원은 CallSpeak의 지속적인 유지보수와 접근성 기능 개선에 큰 힘이 됩니다."
            )
            self.sponsor_github_btn.setText("GitHub Sponsors로 후원하기")
            self.sponsor_coffee_btn.setText("Buy Me a Coffee로 커피 한 잔 후원")

    def _apply_editor_font_size(self, pt: int) -> None:
        font = self.editor.font()
        font.setPointSize(max(12, min(28, pt)))
        self.editor.setFont(font)

    def _update_char_count(self) -> None:
        text = self.editor.toPlainText()
        chunks = TextChunker.split(text)
        if len(chunks) > 1:
            self.char_count_label.setText(f"{len(text)}자 · {len(chunks)}구간 분할")
        else:
            self.char_count_label.setText(f"{len(text)}자")

    def paste_clipboard(self) -> None:
        cb = QApplication.clipboard()
        if cb and cb.text():
            self.editor.setPlainText(cb.text())

    def save_current_phrase(self) -> None:
        text = TextChunker.normalize(self.editor.toPlainText())
        if not text:
            return
        title, ok = QInputDialog.getText(self, "자주 쓰는 문장 저장", "문장 제목:", text=text[:20])
        if ok:
            self.quick_phrases.append(QuickPhrase(title=title.strip() or text[:20], text=text))
            self.store.save_quick_phrases(self.quick_phrases)
            self._render_phrases()

    def _render_phrases(self) -> None:
        self.phrase_list.clear()
        for p in self.quick_phrases:
            item = QListWidgetItem(f"{p.title} — {p.text[:36]}")
            item.setData(Qt.ItemDataRole.UserRole, p.id)
            self.phrase_list.addItem(item)

    def _speak_selected_phrase(self, item: QListWidgetItem) -> None:
        pid = item.data(Qt.ItemDataRole.UserRole)
        for p in self.quick_phrases:
            if p.id == pid:
                self._start_playback_text(p.text, self.settings.output_mode)
                break

    def _delete_selected_phrase(self) -> None:
        row = self.phrase_list.currentRow()
        if 0 <= row < len(self.quick_phrases):
            del self.quick_phrases[row]
            self.store.save_quick_phrases(self.quick_phrases)
            self._render_phrases()

    def _render_queue(self) -> None:
        self.queue_list.clear()
        for idx, (text, mode) in enumerate(self.queue, start=1):
            self.queue_list.addItem(f"{idx}. [{mode.title}] {text[:48]}")
        self.queue_count_label.setText(f"{len(self.queue)}개 대기 중")

    def speak_input(self, mode_override: OutputMode | None) -> None:
        text = TextChunker.normalize(self.editor.toPlainText())
        if not text:
            self.signals.status_changed.emit("읽을 문장을 입력해 주세요.")
            return
        self._start_playback_text(text, mode_override or self.settings.output_mode)

    def enqueue_input(self) -> None:
        text = TextChunker.normalize(self.editor.toPlainText())
        if not text:
            return
        mode = self.settings.output_mode
        if not self._is_playing:
            self._start_playback_text(text, mode)
        else:
            self.queue.append((text, mode))
            self.signals.queue_updated.emit()

    def _start_playback_text(self, text: str, mode: OutputMode) -> None:
        vdev = self._selected_device(self.settings.virtual_output_device_name, require_output=True)
        mdev = self._selected_device(self.settings.monitor_output_device_name, require_output=True)
        mic = self._selected_device(self.settings.microphone_input_device_name, require_input=True)

        guard = FeedbackGuard.validate(mode, vdev, mdev, mic, self.settings.enable_monitoring)
        if guard.is_blocked:
            self.signals.playback_error.emit(guard.blocking_reason or "오디오 장치를 확인하세요.")
            return

        gen = self.router.next_generation()
        self.session_transcript.append(TranscriptEntry(text=text, output_mode=mode))
        self.save_log_btn.setText(f"기록 저장 ({len(self.session_transcript)})")
        self._is_playing = True
        self._is_paused = False
        self.pause_btn.setText("일시 정지")

        voice_id = self.settings.selected_voice_id
        rate = self.settings.rate_multiplier
        enable_mon = self.settings.enable_monitoring

        def worker() -> None:
            try:
                if mode.uses_real_microphone and mic is not None:
                    self.router.start_mic_bridge(mic)
                chunks = TextChunker.split(text)
                for idx, chunk in enumerate(chunks, start=1):
                    self.signals.status_changed.emit(f"읽는 중 ({idx}/{len(chunks)}) · {chunk[:28]}")
                    pcm, _ = self.tts_engine.synthesize_stereo_48k(chunk, voice_id, rate)
                    completed = self.router.play_pcm_blocking(
                        pcm, mode, vdev, mdev, enable_mon, expected_generation=gen
                    )
                    if not completed:
                        return
                self._is_playing = False
                if self.queue:
                    nxt_text, nxt_mode = self.queue.popleft()
                    self.signals.queue_updated.emit()
                    self._start_playback_text(nxt_text, nxt_mode)
                else:
                    self.signals.status_changed.emit("재생 완료")
            except Exception as exc:
                self._is_playing = False
                self.signals.status_changed.emit("오류 발생")
                self.signals.playback_error.emit(str(exc))

        threading.Thread(target=worker, daemon=True).start()

    def toggle_pause(self) -> None:
        if not self._is_playing:
            return
        if self._is_paused:
            self._is_paused = False
            self.router.resume()
            self.pause_btn.setText("일시 정지")
            self.signals.status_changed.emit("이어 읽는 중")
        else:
            self._is_paused = True
            self.router.pause()
            self.pause_btn.setText("이어 읽기")
            self.signals.status_changed.emit("일시 정지됨")

    def stop_speaking(self) -> None:
        self._is_playing = False
        self._is_paused = False
        self.pause_btn.setText("일시 정지")
        self.router.stop_playback()
        self.signals.status_changed.emit("정지됨")

    def cancel_all(self) -> None:
        self.queue.clear()
        self.signals.queue_updated.emit()
        self.stop_speaking()

    # ---------------------------------------------------------------- live captions

    def toggle_live_captions(self) -> None:
        if self.caption_engine.is_running:
            self.stop_live_captions()
        else:
            self.start_live_captions()

    def start_live_captions(self) -> None:
        source_id = self.caption_source_combo.currentData()
        if not source_id:
            QMessageBox.information(
                self, __app_name__,
                "설정 > 통화 오디오 라우팅에서 '실시간 자막 음성 입력'을 먼저 선택해 주세요.",
            )
            return
        device_index = None
        if source_id != LOOPBACK_SOURCE_ID:
            dev = self._selected_device(source_id, require_input=True)
            if dev is None:
                QMessageBox.warning(self, __app_name__, "선택한 자막 입력 장치를 찾을 수 없습니다. 새로고침 후 다시 선택해 주세요.")
                return
            device_index = dev.index
        self.caption_toggle_btn.setEnabled(False)
        self.caption_live_label.setText("자막 엔진 준비 중…")
        QApplication.processEvents()
        try:
            self.caption_engine.start(source_id, device_index)
        except Exception as exc:
            self.caption_live_label.setText("")
            QMessageBox.warning(self, __app_name__, str(exc))
        finally:
            self.caption_toggle_btn.setEnabled(True)
        self._update_caption_button()
        if self.caption_engine.is_running:
            self.caption_live_label.setText("듣는 중…")

    def stop_live_captions(self) -> None:
        self.caption_engine.stop()
        self.caption_meter.setValue(0)
        self.caption_live_label.setText("")
        self._update_caption_button()

    def _update_caption_button(self) -> None:
        is_en = self.settings.app_language == "en"
        running = self.caption_engine.is_running
        if is_en:
            self.caption_toggle_btn.setText("Stop Captions" if running else "Start Captions")
        else:
            self.caption_toggle_btn.setText("자막 중지" if running else "자막 시작")

    def _on_caption_partial(self, text: str) -> None:
        if self.caption_engine.is_running:
            self.caption_live_label.setText(text or "듣는 중…")

    def _on_caption_final(self, text: str) -> None:
        if not text:
            return
        entry = TranscriptEntry(text=text, output_mode=OutputMode.LOCAL_PREVIEW, label=CAPTION_LABEL)
        self.session_transcript.append(entry)
        item = QListWidgetItem(f"[{entry.timestamp.strftime('%H:%M:%S')}] {text}")
        self.caption_list.addItem(item)
        while self.caption_list.count() > 200:
            self.caption_list.takeItem(0)
        self.caption_list.scrollToBottom()
        self.caption_live_label.setText("듣는 중…" if self.caption_engine.is_running else "")
        self._apply_language_labels()

    def _on_caption_error(self, message: str) -> None:
        self.stop_live_captions()
        QMessageBox.warning(self, __app_name__, message)

    def closeEvent(self, event) -> None:
        self.caption_engine.stop()
        self.router.stop_all()
        self.linux_mic.teardown()
        super().closeEvent(event)


def run_app() -> int:
    app = QApplication([])
    app.setApplicationName(__app_name__)
    app.setStyleSheet(APPLE_QSS)
    window = CallSpeakWindow()
    window.show()
    return app.exec()
