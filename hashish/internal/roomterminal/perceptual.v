module roomterminal

// Port of Pi terminals/color-space.ts (MIT, docs/vroom/PI-LICENSE).
// Oklab and OKHSL are Björn Ottosson's color spaces; OKHSL's saturation is relative to the sRGB gamut at each hue and
// lightness. This is a port of his reference implementation (https://bottosson.github.io/posts/colorpicker/),
// Copyright (c) 2021 Björn Ottosson, used under the MIT license:
//
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
// documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
// rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
// permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright
// notice and this permission notice shall be included in all copies or substantial portions of the Software. THE
// SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED.
import math

struct LightVector {
	x f64
	y f64
	z f64
}

const linear_lms = [
	LightVector{0.4122214694707629, 0.5363325372617349, 0.0514459932675022},
	LightVector{0.2119034958178251, 0.6806995506452344, 0.1073969535369405},
	LightVector{0.0883024591900564, 0.2817188391361215, 0.6299787016738222},
]!

const lms_lab = [
	LightVector{0.210454268309314, 0.793617774702305, -0.0040720430116193},
	LightVector{1.9779985324311684, -2.42859224204858, 0.450593709617411},
	LightVector{0.0259040424655478, 0.7827717124575296, -0.8086757549230774},
]!

const lab_lms = [
	LightVector{1, 0.3963377773761749, 0.2158037573099136},
	LightVector{1, -0.1055613458156586, -0.0638541728258133},
	LightVector{1, -0.0894841775298119, -1.2914855480194092},
]!

const lms_linear = [
	LightVector{4.0767416360759583, -3.3077115392580629, 0.2309699031821043},
	LightVector{-1.2684379732850315, 2.6097573492876882, -0.341319376002657},
	LightVector{-0.0041960761386756, -0.7034186179359362, 1.7076146940746117},
]!

fn (v LightVector) dot(w LightVector) f64 {
	return v.x * w.x + v.y * w.y + v.z * w.z
}

fn (v LightVector) transform(m [3]LightVector) LightVector {
	return LightVector{v.dot(m[0]), v.dot(m[1]), v.dot(m[2])}
}

fn (v LightVector) cubes() LightVector {
	return LightVector{v.x * v.x * v.x, v.y * v.y * v.y, v.z * v.z * v.z}
}

fn color_byte(level f64) int {
	if level >= 255 { return 255 }
	if level <= 0 { return 0 }
	return int(math.floor(level + 0.5))
}

fn encoded_channel(x f64) int {
	y := if x > 0.0031308 { 1.055 * math.pow(x, 1.0 / 2.4) - 0.055 } else { 12.92 * x }
	return color_byte(255 * y)
}

fn linear_channel(byte_value int) f64 {
	x := f64(byte_value) / 255.0
	return if x <= 0.04045 { x / 12.92 } else { math.pow((x + 0.055) / 1.055, 2.4) }
}

fn linear_light(rgb int) LightVector {
	return LightVector{linear_channel(rgb >> 16), linear_channel((rgb >> 8) & 255), linear_channel(rgb & 255)}
}

fn perceptual(rgb int) LightVector {
	c := linear_light(rgb).transform(linear_lms)
	return LightVector{math.cbrt(c.x), math.cbrt(c.y), math.cbrt(c.z)}.transform(lms_lab)
}

fn lab_light(l f64, a f64, b f64) LightVector {
	return LightVector{l, a, b}.transform(lab_lms).cubes().transform(lms_linear)
}

fn (v LightVector) packed() int {
	return (encoded_channel(v.x) << 16) | (encoded_channel(v.y) << 8) | encoded_channel(v.z)
}

fn (v LightVector) in_gamut() bool {
	return v.x >= -1e-7 && v.x <= 1.0000001 && v.y >= -1e-7 && v.y <= 1.0000001 && v.z >= -1e-7 && v.z <= 1.0000001
}

fn polar_hue(a f64, b f64) f64 {
	return math.mod(math.atan2(b, a) * 180.0 / math.pi + 360.0, 360.0)
}

// Gamut mapping changes chroma at constant hue and lightness.
fn from_lch(l f64, c f64, h f64) int {
	radians := h * math.pi / 180.0
	a, b := math.cos(radians), math.sin(radians)
	direct := lab_light(l, c * a, c * b)
	if direct.in_gamut() { return direct.packed() }
	mut best := lab_light(l, 0, 0)
	mut low, mut high := 0.0, c
	for _ in 0 .. 20 {
		mid := (low + high) / 2.0
		test := lab_light(l, mid * a, mid * b)
		if test.in_gamut() {
			best = test
			low = mid
		} else {
			high = mid
		}
	}
	return best.packed()
}

const toe_ratio = (1.0 + 0.206) / (1.0 + 0.03)

fn hsl_lightness(x f64) f64 {
	d := toe_ratio * x - 0.206
	return 0.5 * (d + math.sqrt(d * d + 4.0 * 0.03 * toe_ratio * x))
}

// Evaluate the LMS cubic and both derivatives for a Halley step along
// a ray of fixed hue. Each RGB channel uses the same three vectors.
struct LightRay {
	values LightVector
	first  LightVector
	second LightVector
}

fn light_ray(a f64, b f64, l f64, c f64) LightRay {
	s := LightVector{0, a, b}.transform(lab_lms)
	v := LightVector{l + c * s.x, l + c * s.y, l + c * s.z}
	return LightRay{v.cubes(), LightVector{3 * s.x * v.x * v.x, 3 * s.y * v.y * v.y, 3 * s.z * v.z * v.z}, LightVector{6 * s.x * s.x * v.x, 6 * s.y * s.y * v.y, 6 * s.z * s.z * v.z}}
}

fn primary_limit(a f64, b f64) f64 {
	slot := if -1.8817031 * a - 0.80936501 * b > 1 {
		0
	} else if 1.8144408 * a - 1.19445267 * b > 1 {
		1
	} else {
		2
	}
	estimate := match slot {
		0 { 1.19086277 + 1.76576728 * a + 0.59662641 * b + 0.75515197 * a * a + 0.56771245 * a * b }
		1 { 0.73956515 - 0.45954404 * a + 0.08285427 * b + 0.12541073 * a * a - 0.14503204 * a * b }
		else {
			1.35733652 - 0.00915799 * a - 1.1513021 * b - 0.50559606 * a * a + 0.00692167 * a * b
		}
	}
	ray := light_ray(a, b, 1, estimate)
	w := lms_linear[slot]
	f, d, e := w.dot(ray.values), w.dot(ray.first), w.dot(ray.second)
	return estimate - (f * d) / (d * d - 0.5 * f * e)
}

fn gamut_limit(a f64, b f64, l f64, peak_l f64, peak_c f64) f64 {
	if l <= peak_l { return (peak_c * l) / peak_l }
	t := peak_c * (l - 1) / (peak_l - 1)
	ray := light_ray(a, b, l, t)
	mut step := math.max_f64
	for row in lms_linear {
		f := row.dot(ray.values) - 1
		d, e := row.dot(ray.first), row.dot(ray.second)
		u := d / (d * d - 0.5 * f * e)
		if u >= 0 { step = math.min(step, -f * u) }
	}
	return t + step
}

fn light_fourth(x f64) f64 {
	return x * x * x * x
}

fn chroma_stops(l f64, a f64, b f64) (f64, f64, f64) {
	sat := primary_limit(a, b)
	peak := lab_light(1, sat * a, sat * b)
	peak_l := math.cbrt(1.0 / math.max(peak.x, math.max(peak.y, peak.z)))
	peak_c := peak_l * sat
	limit := gamut_limit(a, b, l, peak_l, peak_c)
	k := limit / math.min(l * (peak_c / peak_l), (1 - l) * (peak_c / (1 - peak_l)))
	s := 0.11516993 + 1.0 / (7.4477897 + 4.1590124 * b + a * (-2.19557347 + 1.75198401 * b + a * (-2.13704948 - 10.02301043 * b + a * (-4.24894561 + 5.38770819 * b + 4.69891013 * a))))
	t := 0.11239642 + 1.0 / (1.6132032 - 0.68124379 * b + a * (0.40370612 + 0.90148123 * b + a * (-0.27087943 + 0.6122399 * b + a * (0.00299215 - 0.45399568 * b - 0.14661872 * a))))
	mid := 0.9 * k * math.sqrt(math.sqrt(1.0 / (1.0 / light_fourth(l * s) + 1.0 / light_fourth((1 - l) * t))))
	x, y := l * 0.4, (1 - l) * 0.8
	start := math.sqrt(1.0 / (1.0 / (x * x) + 1.0 / (y * y)))
	return start, mid, limit
}

fn from_hsl(hue f64, sat f64, light f64) int {
	l := (light * light + 0.206 * light) / (toe_ratio * (light + 0.03))
	if l <= 0 || l >= 1 || sat <= 0 { return lab_light(l, 0, 0).packed() }
	angle := 2.0 * math.pi * math.mod(math.mod(hue, 360) + 360, 360) / 360.0
	a, b := math.cos(angle), math.sin(angle)
	start, mid, limit := chroma_stops(l, a, b)
	mut c := 0.0
	if sat < 0.8 {
		t := 1.25 * sat
		k := 0.8 * start
		c = t * k / (1.0 - (1.0 - k / mid) * t)
	} else {
		t := 5.0 * (sat - 0.8)
		k := 0.2 * mid * mid * 1.25 * 1.25 / start
		c = mid + t * k / (1.0 - (1.0 - k / (limit - mid)) * t)
	}
	return lab_light(l, c * a, c * b).packed()
}

struct ColorSource {
	h      f64
	s      f64
	l      f64
	chroma f64
}

fn color_source(color int) ColorSource {
	lab := perceptual(color)
	c := math.hypot(lab.y, lab.z)
	light := hsl_lightness(lab.x)
	if c < 1e-9 || light <= 0 || light >= 1 { return ColorSource{0, 0, light, c} }
	hue := polar_hue(lab.y, lab.z)
	start, mid, limit := chroma_stops(lab.x, lab.y / c, lab.z / c)
	mut sat := 0.0
	if c < mid {
		k := 0.8 * start
		sat = 0.8 * (c / (k + (1 - k / mid) * c))
	} else {
		k := 0.2 * mid * mid * 1.25 * 1.25 / start
		delta := c - mid
		sat = 0.8 + 0.2 * (delta / (k + (1 - k / (limit - mid)) * delta))
	}
	return ColorSource{hue, math.min(1.0, math.max(0.0, sat)), light, c}
}
