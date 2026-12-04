extends RefCounted
class_name GK3Lzo

# LZO1X decompression in GDScript, for barn compression type 2 (most shipped
# assets: BMP, MOD, BSP, MUL, YAK, ANM, SIF, NVC, SHP, ...). A port of minilzo's
# lzo1x_decompress (lzo1x_d.ch, as built for gengine's BarnFile), written as a
# state machine in place of the original gotos. Literal runs and matches are
# copied as slices; an overlapping match (distance < length) repeats its
# `distance`-byte pattern, which is what the byte-by-byte copy produces.
#
# Returns the decompressed bytes, or an empty array for corrupt input (a
# look-behind before the start, running past the input, or more output than
# `out_size`). Like minilzo, input left over after the end marker is accepted.

const M2_MAX_OFFSET := 0x0800

enum { S_START, S_FIRST_LITERAL, S_MATCH, S_MATCH_DONE, S_MATCH_NEXT }

static func decompress(src: PackedByteArray, out_size: int) -> PackedByteArray:
	var out := PackedByteArray()
	var n := src.size()
	if n == 0:
		return out
	var ip := 0
	var t := 0
	var state := S_START
	var m_pos := 0
	var length := 0
	if src[0] > 17:
		t = src[0] - 17
		ip = 1
		if t < 4:
			state = S_MATCH_NEXT
		else:
			if ip + t > n:
				return PackedByteArray()
			out.append_array(src.slice(ip, ip + t))
			ip += t
			state = S_FIRST_LITERAL
	while true:
		match state:
			S_START:
				if ip >= n:
					return PackedByteArray()
				t = src[ip]
				ip += 1
				if t >= 16:
					state = S_MATCH
					continue
				if t == 0:
					while ip < n and src[ip] == 0:
						t += 255
						ip += 1
					if ip >= n:
						return PackedByteArray()
					t += 15 + src[ip]
					ip += 1
				t += 3
				if ip + t > n:
					return PackedByteArray()
				out.append_array(src.slice(ip, ip + t))
				ip += t
				state = S_FIRST_LITERAL
				continue
			S_FIRST_LITERAL:
				if ip >= n:
					return PackedByteArray()
				t = src[ip]
				ip += 1
				if t >= 16:
					state = S_MATCH
					continue
				if ip >= n:
					return PackedByteArray()
				m_pos = out.size() - (1 + M2_MAX_OFFSET) - (t >> 2) - (src[ip] << 2)
				ip += 1
				length = 3
			S_MATCH:
				if t >= 64:
					if ip >= n:
						return PackedByteArray()
					m_pos = out.size() - 1 - ((t >> 2) & 7) - (src[ip] << 3)
					ip += 1
					length = (t >> 5) - 1 + 2
				elif t >= 32:
					t &= 31
					if t == 0:
						while ip < n and src[ip] == 0:
							t += 255
							ip += 1
						if ip >= n:
							return PackedByteArray()
						t += 31 + src[ip]
						ip += 1
					if ip + 2 > n:
						return PackedByteArray()
					m_pos = out.size() - 1 - ((src[ip] >> 2) + (src[ip + 1] << 6))
					ip += 2
					length = t + 2
				elif t >= 16:
					var high := (t & 8) << 11
					t &= 7
					if t == 0:
						while ip < n and src[ip] == 0:
							t += 255
							ip += 1
						if ip >= n:
							return PackedByteArray()
						t += 7 + src[ip]
						ip += 1
					if ip + 2 > n:
						return PackedByteArray()
					var low := (src[ip] >> 2) + (src[ip + 1] << 6)
					ip += 2
					if high + low == 0:
						break   # end of stream marker
					m_pos = out.size() - high - low - 0x4000
					length = t + 2
				else:
					if ip >= n:
						return PackedByteArray()
					m_pos = out.size() - 1 - (t >> 2) - (src[ip] << 2)
					ip += 1
					length = 2
			S_MATCH_DONE:
				t = src[ip - 2] & 3
				state = S_START if t == 0 else S_MATCH_NEXT
				continue
			S_MATCH_NEXT:
				if ip + t + 1 > n:
					return PackedByteArray()
				out.append_array(src.slice(ip, ip + t))
				ip += t
				t = src[ip]
				ip += 1
				state = S_MATCH
				continue
		# Copy `length` bytes from m_pos (reached from S_FIRST_LITERAL / S_MATCH).
		var end := out.size()
		if m_pos < 0 or end + length > out_size:
			return PackedByteArray()
		var distance := end - m_pos
		if distance >= length:
			out.append_array(out.slice(m_pos, m_pos + length))
		else:
			var pattern := out.slice(m_pos, end)
			var left := length
			while left > 0:
				if left >= pattern.size():
					out.append_array(pattern)
					left -= pattern.size()
				else:
					out.append_array(pattern.slice(0, left))
					left = 0
		state = S_MATCH_DONE
	if out.size() > out_size:
		return PackedByteArray()
	return out
