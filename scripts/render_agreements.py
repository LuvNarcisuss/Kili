"""Generate the Kili agreement PDFs for the iPhone app and its public policy links."""
from base64 import b64encode
import json
from pathlib import Path
from reportlab.lib.colors import HexColor
from reportlab.lib.enums import TA_LEFT
from reportlab.lib.styles import ParagraphStyle
from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer
from xml.sax.saxutils import escape

root = Path(__file__).resolve().parents[1]
documents = {}
for route, filename in (("terms", "TermsOfService"), ("privacy", "PrivacyPolicy")):
    pdf_path = root / "Kili/Resources" / f"{filename}.pdf"
    text = (root / "legal" / f"{filename}.md").read_text()
    rows = text.splitlines()
    pdf = SimpleDocTemplate(str(pdf_path), pagesize=(460, 730),
                            leftMargin=34, rightMargin=34, topMargin=32, bottomMargin=30,
                            title=rows[0][2:], author="Kili")
    title = ParagraphStyle("title",fontName="Helvetica-Bold",fontSize=24,leading=29,textColor=HexColor("#24212F"))
    heading = ParagraphStyle("heading",fontName="Helvetica-Bold",fontSize=13,leading=17,spaceBefore=14,spaceAfter=3,textColor=HexColor("#493A88"))
    body = ParagraphStyle("body",fontName="Helvetica",fontSize=11,leading=16,textColor=HexColor("#292635"),alignment=TA_LEFT)
    story = [Paragraph(escape(rows[0][2:]),title),Spacer(1,5),Paragraph(escape(rows[1]),body)]
    for line in rows[2:]:
        if line.startswith("## "):
            story.append(Paragraph(escape(line[3:]),heading))
        elif line.strip():
            story.append(Paragraph(escape(line),body))
    pdf.build(story)
    documents[f"/policies/{route}.pdf"] = b64encode(pdf_path.read_bytes()).decode("ascii")

(root / "supabase/functions/policies/documents.json").write_text(json.dumps(documents, indent=2) + "\n")
