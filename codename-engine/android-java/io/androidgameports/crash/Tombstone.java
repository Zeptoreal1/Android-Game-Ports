package io.androidgameports.crash;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Minimal reader for Android's tombstone protobuf (system/core/debuggerd/proto/tombstone.proto),
 * which ApplicationExitInfo hands out for native crashes. It prints the signal, abort message and
 * the crashing thread's backtrace, which is what a developer needs to find the bug.
 */
final class Tombstone {
	private Tombstone() {}

	/** One decoded protobuf field. */
	private static final class Field {
		int number, type;
		long varint;
		byte[] bytes;
		String text() { return bytes == null ? "" : new String(bytes, StandardCharsets.UTF_8); }
	}

	private static List<Field> parse(byte[] data) {
		List<Field> fields = new ArrayList<>();
		int[] pos = {0};
		while (pos[0] < data.length) {
			long key = varint(data, pos);
			Field f = new Field();
			f.number = (int) (key >>> 3);
			f.type = (int) (key & 7);
			switch (f.type) {
				case 0: f.varint = varint(data, pos); break;
				case 1: f.varint = fixed(data, pos, 8); break;
				case 5: f.varint = fixed(data, pos, 4); break;
				case 2: {
					int length = (int) varint(data, pos);
					if (length < 0 || pos[0] + length > data.length) throw new IllegalArgumentException("bad length");
					f.bytes = new byte[length];
					System.arraycopy(data, pos[0], f.bytes, 0, length);
					pos[0] += length;
					break;
				}
				default: throw new IllegalArgumentException("wire type " + f.type);
			}
			fields.add(f);
		}
		return fields;
	}

	private static long varint(byte[] data, int[] pos) {
		long result = 0;
		for (int shift = 0; shift < 64; shift += 7) {
			if (pos[0] >= data.length) throw new IllegalArgumentException("truncated");
			byte b = data[pos[0]++];
			result |= (long) (b & 0x7f) << shift;
			if ((b & 0x80) == 0) return result;
		}
		throw new IllegalArgumentException("varint too long");
	}

	private static long fixed(byte[] data, int[] pos, int size) {
		if (pos[0] + size > data.length) throw new IllegalArgumentException("truncated");
		long result = 0;
		for (int i = 0; i < size; i++) result |= (long) (data[pos[0]++] & 0xff) << (8 * i);
		return result;
	}

	private static Field first(List<Field> fields, int number) {
		for (Field f : fields) if (f.number == number) return f;
		return null;
	}

	static String describe(byte[] data) {
		StringBuilder out = new StringBuilder();
		try {
			List<Field> tomb = parse(data);
			long pid = 0, tid = 0;
			for (Field f : tomb) {
				switch (f.number) {
					case 2: out.append("build: ").append(f.text()).append('\n'); break;
					case 4: out.append("time: ").append(f.text()).append('\n'); break;
					case 5: pid = f.varint; break;
					case 6: tid = f.varint; break;
					case 9: out.append("cmdline: ").append(f.text()).append('\n'); break;
					case 14: if (!f.text().isEmpty()) out.append("abort message: ").append(f.text()).append('\n'); break;
				}
			}
			out.append("pid ").append(pid).append(", crashing tid ").append(tid).append('\n');

			Field signal = first(tomb, 10);
			if (signal != null && signal.bytes != null) {
				List<Field> s = parse(signal.bytes);
				Field name = first(s, 2), code = first(s, 4), hasAddr = first(s, 8), addr = first(s, 9);
				out.append("signal: ").append(name == null ? "?" : name.text())
					.append(" (").append(code == null ? "?" : code.text()).append(")");
				if (hasAddr != null && hasAddr.varint != 0 && addr != null)
					out.append(", fault address 0x").append(Long.toHexString(addr.varint));
				out.append('\n');
			}
			for (Field f : tomb) {
				if (f.number != 15 || f.bytes == null) continue; // Cause
				Field message = first(parse(f.bytes), 1);
				if (message != null) out.append("cause: ").append(message.text()).append('\n');
			}

			// threads: map<uint32, Thread> = repeated entry { key = 1; value = 2; }
			List<Field> crashing = null, any = null;
			for (Field f : tomb) {
				if (f.number != 16 || f.bytes == null) continue;
				List<Field> entry = parse(f.bytes);
				Field key = first(entry, 1), value = first(entry, 2);
				if (value == null || value.bytes == null) continue;
				List<Field> thread = parse(value.bytes);
				if (any == null) any = thread;
				if (key != null && key.varint == tid) crashing = thread;
			}
			if (crashing == null) crashing = any;
			if (crashing != null) {
				Field threadName = first(crashing, 2);
				out.append("\nbacktrace of thread \"").append(threadName == null ? "?" : threadName.text()).append("\":\n");
				int index = 0;
				for (Field f : crashing) {
					if (f.number == 7) out.append("  note: ").append(f.text()).append('\n');
					if (f.number != 4 || f.bytes == null) continue; // BacktraceFrame
					List<Field> frame = parse(f.bytes);
					Field relPc = first(frame, 1), fn = first(frame, 4), off = first(frame, 5), file = first(frame, 6);
					out.append(String.format("  #%02d pc %016x  %s", index++, relPc == null ? 0 : relPc.varint,
						file == null ? "?" : file.text()));
					if (fn != null && fn.bytes != null && fn.bytes.length > 0)
						out.append(" (").append(fn.text()).append('+').append(off == null ? 0 : off.varint).append(')');
					out.append('\n');
				}
			}
		} catch (Throwable e) {
			out.append("(could not fully decode the tombstone: ").append(e).append(")\n");
		}
		return out.toString();
	}
}
