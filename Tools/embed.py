"""把只读脚本编入可执行文件，避免从可修改的偏好设置或网络加载指令。"""
from base64 import b64encode
from pathlib import Path
import sys

base = Path(__file__).resolve().parent.parent
source = (base / "Sources/collector.py").read_bytes()
compile(source, "collector.py", "exec")
payload = b64encode(source).decode("ascii")
Path(sys.argv[1]).write_text(
    'import Foundation\nenum EmbeddedCollector { static let program = Data(base64Encoded: "'
    + payload + '")! }\n', encoding="utf-8")
