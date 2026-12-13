module retail.protocol.limits;

/// Sandbox bound including the four-byte opcode, excluding the framing header.
enum maxFrame = 64 * 1024;
