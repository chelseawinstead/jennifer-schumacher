#!/usr/bin/env python3
"""
Build the Vision Board pages by wrapping their content in the site's own
header and footer, taken from about/index.html.

    python3 tools/vision_board/build.py

Re-run it after any refresh.py so the nav and footer match the latest
Claude Design export. vision-board/ is not in refresh.py's GENERATED list,
so a refresh never deletes these pages.
"""
import os, shutil
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SHELL = os.path.join(REPO, "about", "index.html")

TITLE = "Vision Board Crew 2027 | Jennifer Schumacher"
DESC = ("Vision Board Crew 2027, January 8-9 at the ANdAZ Resort in Scottsdale. "
        "Register and reserve one of 50 seats.")


def shell_parts(html):
    head_end = html.index("</head>")
    head = html[:head_end]
    # the page content starts at the first header/section after the social row
    social = html.index('class="social-row"')
    start = re.search(r"\n<(header|section|main)\b", html[social:]).start() + social + 1
    foot = html.index("<footer")
    return head, html[head_end:start], html[foot:]


def fix_head(head, canonical, noindex):
    head = re.sub(r"<title>.*?</title>", "<title>%s</title>" % TITLE, head, flags=re.S)
    head = re.sub(r'(<meta name="description" content=")[^"]*', r"\g<1>" + DESC, head)
    head = re.sub(r'(<meta property="og:title" content=")[^"]*', r"\g<1>" + TITLE, head)
    head = re.sub(r'(<meta property="og:description" content=")[^"]*', r"\g<1>" + DESC, head)
    head = re.sub(r'(<meta property="og:url" content=")[^"]*', r"\g<1>" + canonical, head)
    head = re.sub(r'(<link rel="canonical" href=")[^"]*', r"\g<1>" + canonical, head)
    if noindex:
        head = head.replace("<meta charset=\"utf-8\">",
                            "<meta charset=\"utf-8\">\n<meta name=\"robots\" content=\"noindex, nofollow\">", 1)
    return head


def main():
    html = open(SHELL, encoding="utf-8").read()
    head, nav, footer = shell_parts(html)
    # no nav item is "current" on this page
    nav = re.sub(r'(class="navlink") style="color:#002349;border-bottom:1px solid #002349;padding-bottom:3px;"',
                 r"\1", nav)

    content = open(os.path.join(HERE, "register-content.html"), encoding="utf-8").read()
    out_dir = os.path.join(REPO, "vision-board")
    os.makedirs(out_dir, exist_ok=True)
    page = fix_head(head, "https://www.schumacherliving.com/vision-board", noindex=True) + nav + content + "\n" + footer
    with open(os.path.join(out_dir, "index.html"), "w", encoding="utf-8") as f:
        f.write(page)

    # guest payment page (linked from the welcome email), one level deeper so the base href needs one more ../
    pay = open(os.path.join(HERE, "pay-content.html"), encoding="utf-8").read()
    pay_head = fix_head(head, "https://www.schumacherliving.com/vision-board/pay", noindex=True)
    pay_head = pay_head.replace('<base href="../">', '<base href="../../">', 1)
    pay_head = re.sub(r"<title>.*?</title>", "<title>Your Vision Board Crew seat | Jennifer Schumacher</title>", pay_head, flags=re.S)
    os.makedirs(os.path.join(out_dir, "pay"), exist_ok=True)
    with open(os.path.join(out_dir, "pay", "index.html"), "w", encoding="utf-8") as f:
        f.write(pay_head + nav + pay + "\n" + footer)

    # private seat-swap page for a paid guest who can't come (Jennifer sends them their own link)
    sw = open(os.path.join(HERE, "swap-content.html"), encoding="utf-8").read()
    sw_head = fix_head(head, "https://www.schumacherliving.com/vision-board/swap", noindex=True)
    sw_head = sw_head.replace('<base href="../">', '<base href="../../">', 1)
    sw_head = re.sub(r"<title>.*?</title>", "<title>Pass on your seat | Vision Board Crew</title>", sw_head, flags=re.S)
    os.makedirs(os.path.join(out_dir, "swap"), exist_ok=True)
    with open(os.path.join(out_dir, "swap", "index.html"), "w", encoding="utf-8") as f:
        # no website header or nav on this page: just the opening <body> tag, then the swap content
        body_open = nav[:nav.index(">", nav.index("<body")) + 1]
        f.write(sw_head + body_open + "\n" + sw + "\n" + footer[footer.index("</footer>") + len("</footer>"):].replace("</div>", "", 1))

    # new-guest form for a seat swap: someone not on the waitlist takes a paid guest's seat (/vision-board/swap/new?k=...)
    sn = open(os.path.join(HERE, "swapnew-content.html"), encoding="utf-8").read()
    sn_head = fix_head(head, "https://www.schumacherliving.com/vision-board/swap/new", noindex=True)
    sn_head = sn_head.replace('<base href="../">', '<base href="../../../">', 1)
    sn_head = re.sub(r"<title>.*?</title>", "<title>Take a seat | Vision Board Crew</title>", sn_head, flags=re.S)
    os.makedirs(os.path.join(out_dir, "swap", "new"), exist_ok=True)
    with open(os.path.join(out_dir, "swap", "new", "index.html"), "w", encoding="utf-8") as f:
        f.write(sn_head + body_open + "\n" + sn + "\n" + footer[footer.index("</footer>") + len("</footer>"):].replace("</div>", "", 1))

    # local guests' free sign-up page (Vision Board Party, Saturday only)
    loc = open(os.path.join(HERE, "local-content.html"), encoding="utf-8").read()
    loc_head = fix_head(head, "https://www.schumacherliving.com/vision-board/local", noindex=True)
    loc_head = loc_head.replace('<base href="../">', '<base href="../../">', 1)
    loc_head = re.sub(r"<title>.*?</title>", "<title>Vision Board Party | Jennifer Schumacher</title>", loc_head, flags=re.S)
    os.makedirs(os.path.join(out_dir, "local"), exist_ok=True)
    with open(os.path.join(out_dir, "local", "index.html"), "w", encoding="utf-8") as f:
        f.write(loc_head + nav + loc + "\n" + footer)

    # home-screen icon settings for the guest app (no start_url: each saved icon opens that guest's own link)
    shutil.copyfile(os.path.join(HERE, "vbc-2027.webmanifest"), os.path.join(out_dir, "vbc-2027.webmanifest"))
    # attendee agenda app (opened with each paid guest's personal link)
    agenda = open(os.path.join(HERE, "agenda.html"), encoding="utf-8").read()
    os.makedirs(os.path.join(out_dir, "2027-agenda"), exist_ok=True)
    with open(os.path.join(out_dir, "2027-agenda", "index.html"), "w", encoding="utf-8") as f:
        f.write(agenda)

    # volunteers' check-in table page (its own PIN)
    ci = open(os.path.join(HERE, "checkin.html"), encoding="utf-8").read()
    for sub in ("", "friday", "morning", "party"):  # /checkin/friday, /checkin/morning and /checkin/party open straight to that day
        d = os.path.join(out_dir, "checkin", sub)
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "index.html"), "w", encoding="utf-8") as f:
            f.write(ci)

    team = open(os.path.join(HERE, "team.html"), encoding="utf-8").read()
    os.makedirs(os.path.join(out_dir, "team"), exist_ok=True)
    with open(os.path.join(out_dir, "team", "index.html"), "w", encoding="utf-8") as f:
        f.write(team)
    print("built vision-board/index.html (%d bytes), vision-board/pay/index.html and vision-board/team/index.html" % len(page))


if __name__ == "__main__":
    sys.exit(main())
