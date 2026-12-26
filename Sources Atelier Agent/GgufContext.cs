using System;
using System.IO;
using System.Text;

static class GgufContext
{
    static readonly int[] Width = { 1, 1, 2, 2, 4, 4, 4, 1, 0, 0, 8, 8, 8 };

    public static int Read(string path)
    {
        try {
            using (var reader = new BinaryReader(File.OpenRead(path), Encoding.UTF8)) {
                if (reader.ReadUInt32() != 0x46554747) return 0;
                uint version = reader.ReadUInt32();
                if (version != 2 && version != 3) return 0;
                reader.ReadUInt64();
                ulong count = reader.ReadUInt64();
                if (count > 100000) return 0;
                for (ulong i = 0; i < count; i++) {
                    ulong size = reader.ReadUInt64();
                    if (size > 1024) return 0;
                    string name = Encoding.UTF8.GetString(reader.ReadBytes((int)size));
                    uint type = reader.ReadUInt32();
                    if (name.EndsWith(".context_length", StringComparison.Ordinal) && (type == 4 || type == 5))
                        return Math.Max(0, reader.ReadInt32());
                    Skip(reader, type);
                }
            }
        } catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        catch (OverflowException) { }
        return 0;
    }

    static void Skip(BinaryReader reader, uint type)
    {
        if (type == 8) { Advance(reader, reader.ReadUInt64()); return; }
        if (type == 9) {
            uint element = reader.ReadUInt32();
            ulong count = reader.ReadUInt64();
            if (element == 8 && count <= 3000000) {
                for (ulong i = 0; i < count; i++) Advance(reader, reader.ReadUInt64());
                return;
            }
            Advance(reader, checked(count * (ulong)FixedWidth(element)));
            return;
        }
        Advance(reader, (ulong)FixedWidth(type));
    }

    static int FixedWidth(uint type)
    {
        if (type >= Width.Length || Width[type] == 0) throw new InvalidDataException("Type de métadonnée GGUF inconnu.");
        return Width[type];
    }

    static void Advance(BinaryReader reader, ulong count)
    {
        var stream = reader.BaseStream;
        if (count > (ulong)(stream.Length - stream.Position)) throw new EndOfStreamException();
        stream.Position += (long)count;
    }
}
