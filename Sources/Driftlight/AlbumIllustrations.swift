import AppKit
import QuartzCore

/// The large illustration belongs to the track. A smaller detail travels with each phrase.
struct AlbumIllustrations {
    let color: NSColor
    let second: NSColor
    let scale: CGFloat
    let still: Bool
    let cover: CGImage?

    private var light: NSColor { color.blended(withFraction: 0.60, of: .white) ?? .white }
    private var dark: NSColor { second.blended(withFraction: 0.88, of: .black) ?? .black }

    @discardableResult
    private func shape(_ p: CGPath, _ fill: NSColor?, in parent: CALayer,
                       stroke: NSColor? = nil, width: CGFloat = 1) -> CAShapeLayer {
        let l = CAShapeLayer()
        l.contentsScale = scale
        l.path = p
        l.fillColor = fill?.cgColor
        l.strokeColor = stroke?.cgColor
        l.lineWidth = width
        l.lineCap = .round
        parent.addSublayer(l)
        return l
    }

    private func circle(_ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2*r, height: 2*r), transform: nil)
    }

    private func move(_ l: CALayer, _ key: String, _ from: CGFloat, _ to: CGFloat,
                      _ duration: Double, loop: Bool = false) {
        guard !still else { return }
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from; a.toValue = to; a.duration = duration
        a.autoreverses = !loop; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: loop ? .linear : .easeInEaseOut)
        l.add(a, forKey: key)
    }

    private func glow(_ parent: CALayer, at p: CGPoint, radius: CGFloat, tint: NSColor) {
        let l = CAGradientLayer()
        l.bounds = CGRect(x: 0, y: 0, width: 2*radius, height: 2*radius)
        l.position = p; l.type = .radial
        l.startPoint = CGPoint(x: 0.5, y: 0.5); l.endPoint = CGPoint(x: 1, y: 1)
        l.colors = [tint.cgColor, tint.withAlphaComponent(0).cgColor]
        parent.addSublayer(l)
    }

    private func blossom(_ parent: CALayer, at pt: CGPoint, radius r: CGFloat) {
        let flower = CALayer()
        flower.position = pt
        parent.addSublayer(flower)
        let petal = CGMutablePath()
        petal.move(to: .zero)
        petal.addCurve(to: CGPoint(x: 0, y: r*0.88), control1: CGPoint(x: -r*0.62, y: r*0.38),
                       control2: CGPoint(x: -r*0.32, y: r*1.28))
        petal.addCurve(to: .zero, control1: CGPoint(x: r*0.32, y: r*1.28),
                       control2: CGPoint(x: r*0.62, y: r*0.38))
        for i in 0..<5 {
            let l = shape(petal, light.withAlphaComponent(0.85), in: flower)
            l.transform = CATransform3DMakeRotation(CGFloat(i)*2 * .pi/5, 0, 0, 1)
        }
        shape(circle(r*0.16), second, in: flower)
    }

    func scenery(_ look: Look, on art: CALayer) {
        let w = art.bounds.width, h = art.bounds.height
        switch look {
        case .metro:
            let horizon = CGPoint(x: 0.27*w, y: h*0.16)
            glow(art, at: horizon, radius: h*0.48, tint: light.withAlphaComponent(0.48))
            shape(circle(h*0.104), light, in: art).position = horizon
            for j in 0..<3 {
                let buildings = CGMutablePath(), lights = CGMutablePath()
                let b = w / CGFloat(40-j*6)
                for i in 0..<46 {
                    let x = CGFloat(i-3)*b
                    let roof = h*(0.058 + CGFloat((i*13+i*i*3+j*17)%23)*0.0065) * (1-CGFloat(j)*0.24)
                    buildings.addRect(CGRect(x: x, y: 0, width: b+1, height: roof))
                    if i%7 == 0 { buildings.addRect(CGRect(x: x+b*0.4, y: roof, width: 1.4, height: b*0.4)) }
                    for row in 1...6 where CGFloat(row)*b*0.18 < roof {
                        for col in 1...4 where (col*7+row*5+i*3)%11 < 3 {
                            lights.addRect(CGRect(x: x+CGFloat(col)*b*0.18, y: CGFloat(row)*b*0.16, width: b*0.082, height: b*0.046))
                        }
                    }
                }
                let strip = CALayer()
                art.addSublayer(strip)
                let ink = second.blended(withFraction: 0.68+CGFloat(j)*0.14, of: .black) ?? dark
                shape(buildings, ink, in: strip)
                shape(lights, light.withAlphaComponent(0.3+CGFloat(j)*0.12), in: strip)
                move(strip, "position.x", 0, -b*1.8, Double(26-j*6))
            }
            let track = CGMutablePath()
            let rail = h*0.065
            track.addRect(CGRect(x: 0, y: rail-3, width: w, height: 3))
            for i in 0..<14 {
                track.addRect(CGRect(x: CGFloat(i)*w/13, y: 0, width: h*0.009, height: rail))
            }
            shape(track, dark, in: art)
            let train = CALayer()
            train.position = CGPoint(x: w*0.4, y: rail)
            art.addSublayer(train)
            for i in 0..<4 {
                let x = CGFloat(i)*h*0.13
                let car = CGPath(roundedRect: CGRect(x: x, y: 0, width: h*0.127, height: h*0.029),
                                 cornerWidth: h*0.006, cornerHeight: h*0.006, transform: nil)
                shape(car, dark, in: train, stroke: light.withAlphaComponent(0.36), width: 0.7)
                let windows = CGMutablePath()
                for j in 0..<7 {
                    windows.addRect(CGRect(x: x+h*(0.008+CGFloat(j)*0.016), y: h*0.012, width: h*0.011, height: h*0.010))
                }
                shape(windows, light.withAlphaComponent(0.78), in: train)
            }
            move(train, "position.x", -h*0.53, w, 20, loop: true)
        case .sakura:
            for side in [0, 1] {
                let branch = CALayer()
                branch.position = CGPoint(x: side == 0 ? 0 : w, y: h*(side == 0 ? 0.76 : 0.12))
                if side == 1 { branch.transform = CATransform3DMakeRotation(.pi, 0, 0, 1) }
                art.addSublayer(branch)
                for j in 0..<3 {
                    let stem = CGMutablePath()
                    let l = h*(0.48-CGFloat(j)*0.10)
                    let bend = h*(0.22-CGFloat(j)*0.12)
                    for i in 0...24 {
                        let t = CGFloat(i)/24
                        let p = CGPoint(x: t*l, y: bend*(2*t-t*t)+h*0.012*sin(9*t))
                        if i == 0 { stem.move(to: p) } else { stem.addLine(to: p) }
                    }
                    shape(stem, nil, in: branch, stroke: light.withAlphaComponent(0.38), width: h*0.002)
                    for i in 1...7 {
                        let t = (CGFloat(i)-0.16*abs(sin(CGFloat(i*7+j))))/7
                        let p = CGPoint(x: t*l, y: bend*(2*t-t*t)+h*0.012*sin(9*t))
                        let tip = CGPoint(x: p.x+h*0.028, y: p.y + (i%2 == 0 ? 1 : -1)*h*0.036)
                        let twig = CGMutablePath()
                        twig.move(to: p); twig.addLine(to: tip)
                        shape(twig, nil, in: branch, stroke: light.withAlphaComponent(0.4), width: h*0.0015)
                        blossom(branch, at: tip, radius: h*(0.010+CGFloat((i+j)%3)*0.005))
                        if i%2 == 0 { blossom(branch, at: p, radius: h*0.011) }
                    }
                }
                move(branch, "position.y", branch.position.y, branch.position.y+h*0.012, 7+Double(side))
            }
        case .fireflies:
            for i in 0..<32 {
                let p = CGPoint(x: w*CGFloat((i*43+9)%101)/101, y: h*CGFloat((i*i*7+i*11+3)%97)/97)
                let mote = CALayer()
                mote.position = p; art.addSublayer(mote)
                let r = h*CGFloat(2+i%3)*0.00072
                glow(mote, at: .zero, radius: 10*r, tint: light.withAlphaComponent(0.46))
                shape(circle(r), light, in: mote)
                move(mote, "position.y", p.y, p.y+h*0.065, 4+Double(i%6))
                move(mote, "position.x", p.x, p.x+w*(i%2 == 0 ? 0.026 : -0.026), 5+Double(i%8))
                move(mote, "opacity", 0.14, 0.84, 2.1+Double(i%7)*0.37)
            }
        case .vinyl, .eclipse:
            let p = CGPoint(x: w*0.85, y: h*0.72)
            glow(art, at: p, radius: h*0.50, tint: light.withAlphaComponent(0.54))
            let disc = CALayer()
            disc.position = p; art.addSublayer(disc)
            let r = h*(look == .vinyl ? 0.38 : 0.205)
            shape(circle(r), dark, in: disc, stroke: light.withAlphaComponent(0.56), width: h*0.002)
            if look == .vinyl {
                disc.opacity = 0.73
                grooves(disc, radius: r)
            } else {
                let arc = shape(circle(r), nil, in: disc, stroke: light, width: 0.008*h)
                arc.strokeStart = 0.32; arc.strokeEnd = 0.64
                arc.shadowColor = light.cgColor; arc.shadowRadius = h*0.02; arc.shadowOpacity = 1
                for i in 1...3 {
                    shape(circle(r*(1+CGFloat(i)*0.17)), nil, in: disc, stroke: light.withAlphaComponent(0.18))
                }
                move(disc, "transform.rotation.z", 0, 2 * .pi, 55, loop: true)
            }
        case .equalizer:
            for i in 0..<48 {
                let x = (CGFloat(i)+0.5)*w/48
                let bar = CGMutablePath()
                bar.move(to: .zero); bar.addLine(to: CGPoint(x: 0, y: h*0.17))
                let l = shape(bar, nil, in: art, stroke: (i%3 == 0 ? light : second).withAlphaComponent(0.18), width: w/85)
                l.position.x = x
                let value = 0.3 + 0.6*abs(sin(CGFloat(i)*0.32))
                l.name = "spectrumBar"
                l.strokeEnd = value
                move(l, "strokeEnd", value, 1-value*0.75, 1.8+Double(i%7)*0.23)
            }
        default: break
        }
    }

    private func grooves(_ disc: CALayer, radius r: CGFloat) {
        let lines = CGMutablePath()
        for i in 0..<21 { lines.addPath(circle(r*(0.39+CGFloat(i)*0.028))) }
        shape(lines, nil, in: disc, stroke: light.withAlphaComponent(0.16), width: max(0.55, r*0.003))
        for start: CGFloat in [0.12, 0.62] {
            let shine = shape(circle(r*0.68), nil, in: disc, stroke: light.withAlphaComponent(0.08), width: r*0.57)
            shine.strokeStart = start; shine.strokeEnd = start+0.065; shine.lineCap = .butt
        }
        let label = CALayer()
        label.frame = CGRect(x: -r*0.34, y: -r*0.34, width: r*0.68, height: r*0.68)
        label.backgroundColor = color.cgColor; label.cornerRadius = r*0.34
        label.contents = cover; label.contentsGravity = .resizeAspectFill; label.masksToBounds = true
        disc.addSublayer(label)
        shape(circle(r*0.052), dark, in: disc, stroke: light, width: 1)
        move(disc, "transform.rotation.z", 0, -2 * .pi, 36, loop: true)
    }

    func ornament(_ look: Look, in parent: CALayer, center: CGPoint, radius r: CGFloat,
                  starts: [Double], born: CFTimeInterval) {
        let mark = CALayer()
        mark.name = "ornament"
        mark.bounds = CGRect(x: -2*r, y: -r, width: 4*r, height: 2*r)
        mark.position = center
        parent.addSublayer(mark)
        switch look {
        case .vinyl:
            shape(circle(r), dark, in: mark, stroke: light)
            grooves(mark, radius: r)
        case .sakura:
            blossom(mark, at: .zero, radius: r)
            move(mark, "transform.rotation.z", -0.25, 0.25, 3)
        case .metro:
            let track = CGMutablePath()
            track.move(to: CGPoint(x: -1.9*r, y: 0)); track.addLine(to: CGPoint(x: 1.9*r, y: 0))
            shape(track, nil, in: mark, stroke: light, width: r*0.12)
            for i in -1...1 {
                shape(circle(r*0.22), dark, in: mark, stroke: light).position.x = CGFloat(i)*1.7*r
            }
            let dot = shape(circle(r*0.22), light, in: mark)
            move(dot, "position.x", -1.7*r, 1.7*r, 2.6)
        case .equalizer:
            let count = min(15, max(5, starts.count))
            for i in 0..<count {
                let x = (CGFloat(i)/CGFloat(count-1)-0.5)*3.5*r
                let path = CGMutablePath()
                let len = (0.24+abs(sin(CGFloat(i)*1.3))*0.69)*r
                path.move(to: CGPoint(x: x, y: look == .metro ? -r*0.52 : -len))
                path.addLine(to: CGPoint(x: x, y: len))
                let bar = shape(path, nil, in: mark, stroke: light, width: max(1, r*2/CGFloat(count)))
                bar.strokeEnd = 0.65
                if !still {
                    let a = CAKeyframeAnimation(keyPath: "strokeEnd")
                    a.values = [0.65, 1, 0.65]; a.duration = 0.50
                    a.beginTime = born + starts[i*starts.count/count]
                    bar.add(a, forKey: "note")
                }
            }
        case .fireflies:
            for i in -1...1 {
                let dot = CALayer()
                mark.addSublayer(dot)
                dot.position.x = r*CGFloat(i)*1.25
                glow(dot, at: .zero, radius: r, tint: light.withAlphaComponent(0.63))
                shape(circle(r*0.18), light, in: dot)
                move(dot, "position.y", -r*0.32, r*0.32, 1.3+Double(i)*0.45)
            }
        case .eclipse:
            let crescent = CGMutablePath()
            crescent.addArc(center: .zero, radius: r, startAngle: .pi/2, endAngle: 1.5 * .pi, clockwise: false)
            crescent.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: -r*0.62, y: 0))
            shape(crescent, light, in: mark)
            let star = shape(circle(r*0.17), light, in: mark)
            star.position = CGPoint(x: 0.65*r, y: 0.24*r)
            move(star, "opacity", 0.45, 1, 2)
        default: break
        }
    }
}
