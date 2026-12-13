import math, sys
import cairocffi as cairo

S = 1024
ACCENT = (0.24, 0.95, 0.65)

def rrect(cr, x, y, w, h, r):
    cr.new_sub_path()
    cr.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    cr.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    cr.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    cr.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    cr.close_path()

def glow(cr, cx, cy, r, color, alpha):
    g = cairo.RadialGradient(cx, cy, 0, cx, cy, r)
    g.add_color_stop_rgba(0, *color, alpha)
    g.add_color_stop_rgba(0.45, *color, alpha * 0.35)
    g.add_color_stop_rgba(1, *color, 0)
    cr.set_source(g)
    cr.arc(cx, cy, r, 0, 2 * math.pi)
    cr.fill()

def draw(path):
    surf = cairo.ImageSurface(cairo.FORMAT_RGB24, S, S)
    cr = cairo.Context(surf)

    # Background: deep graphite diagonal gradient
    bg = cairo.LinearGradient(0, 0, S, S)
    bg.add_color_stop_rgb(0, 0.118, 0.133, 0.165)
    bg.add_color_stop_rgb(1, 0.035, 0.040, 0.052)
    cr.set_source(bg)
    cr.paint()

    # Ambient accent glow behind the device
    glow(cr, 500, 530, 480, ACCENT, 0.20)

    # Device geometry
    bx, by, bw, bh, br = 232, 252, 520, 520, 128

    # Lever arm (behind body): short paddle hanging from the underside,
    # swung toward "pressed", like the real Bot arm
    px, py = bx + bw - 60, by + 150
    cr.save()
    cr.translate(px, py)
    cr.rotate(math.radians(-58))
    aw, ah = 104, 210
    cr.save()
    rrect(cr, -aw / 2, 0, aw, ah, 46)
    cr.set_source_rgba(*ACCENT, 0.22)
    cr.set_line_width(40)
    cr.stroke()
    cr.restore()
    arm = cairo.LinearGradient(-aw / 2, 0, aw / 2, 0)
    arm.add_color_stop_rgb(0, 0.50, 1.0, 0.78)
    arm.add_color_stop_rgb(1, 0.12, 0.76, 0.50)
    rrect(cr, -aw / 2, 0, aw, ah, 46)
    cr.set_source(arm)
    cr.fill()
    # tip pad
    rrect(cr, -aw / 2 + 18, ah - 46, aw - 36, 24, 12)
    cr.set_source_rgba(1, 1, 1, 0.35)
    cr.fill()
    cr.restore()

    # Body shadow
    for i in range(18):
        a = 0.035 * (1 - i / 18)
        rrect(cr, bx - i * 2 + 6, by + 40 + i * 2, bw + i * 4 - 12, bh, br + i * 2)
        cr.set_source_rgba(0, 0, 0, a)
        cr.fill()

    # Body
    body = cairo.LinearGradient(bx, by, bx + bw * 0.4, by + bh)
    body.add_color_stop_rgb(0, 0.985, 0.988, 0.995)
    body.add_color_stop_rgb(1, 0.780, 0.800, 0.840)
    rrect(cr, bx, by, bw, bh, br)
    cr.set_source(body)
    cr.fill()

    # Top highlight bevel
    hl = cairo.LinearGradient(0, by, 0, by + 120)
    hl.add_color_stop_rgba(0, 1, 1, 1, 0.9)
    hl.add_color_stop_rgba(1, 1, 1, 1, 0)
    rrect(cr, bx + 6, by + 6, bw - 12, bh - 12, br - 6)
    cr.set_source(hl)
    cr.set_line_width(6)
    cr.stroke()

    # Inset face
    fx, fy, fw, fh, fr = bx + 70, by + 70, bw - 140, bh - 140, 84
    face = cairo.LinearGradient(0, fy, 0, fy + fh)
    face.add_color_stop_rgb(0, 0.105, 0.118, 0.145)
    face.add_color_stop_rgb(1, 0.060, 0.068, 0.085)
    rrect(cr, fx, fy, fw, fh, fr)
    cr.set_source(face)
    cr.fill()

    # Power glyph with glow
    cx, cy = fx + fw / 2, fy + fh / 2
    glow(cr, cx, cy, 175, ACCENT, 0.55)
    cr.set_line_cap(cairo.LINE_CAP_ROUND)
    cr.set_source_rgb(*ACCENT)
    cr.set_line_width(34)
    r = 92
    gap = math.radians(52)
    cr.arc(cx, cy, r, -math.pi / 2 + gap, -math.pi / 2 - gap + 2 * math.pi)
    cr.stroke()
    cr.move_to(cx, cy - r - 22)
    cr.line_to(cx, cy - 8)
    cr.stroke()

    surf.write_to_png(path)

draw(sys.argv[1] if len(sys.argv) > 1 else "icon.png")
