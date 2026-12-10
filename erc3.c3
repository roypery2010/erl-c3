module erc3;
import std::io;
import libc;

alias Word = uint;
alias Byte = char;

struct File_Header @packed
{
    Byte[4] for1;
    Byte[4] size;
    Byte[4] beam;
}

struct Block_Header @packed
{
    Byte[Word::size] name;
    Byte[Word::size] size_buf;
    Byte[Word::size] num_of_atoms_buf;
}

struct Chunk_Header @packed
{
    Byte[4] name;
    Byte[4] size_buf;
}

struct Code_Subheader @packed
{
    Byte[4] sub_size;
}

struct Atom_Body @packed
{
    Byte[32][32] name;
    usz name_len;
}

struct Str_T @packed
{
    Byte* data;
    usz len;
}

struct Import_Entry @packed
{
    Byte[4] mod_atom_idx;
    Byte[4] func_atom_idx;
    Byte[4] arity;
}

struct Imp_T @packed
{
    Byte[4] count_buf;
    Import_Entry* entries;
    usz count;
}

fn usz decode_big_endian(Byte* buf, usz buf_s)
{
    if (!buf || buf_s == 0) return 0;
    usz val = 0;
    for (usz i = 0; i < buf_s; i++)
    {
        val = (val << 8) | (usz)buf[i];
    }
    return val;
}

fn usz align_by_four(usz n)
{
    return (n + 3) & ~(usz)3;
}

fn void read_str_t(CFile fp, usz payload_size, Str_T* out_str)
{
    out_str.len = payload_size;
    out_str.data = payload_size > 0 ? (Byte*)libc::malloc(payload_size) : null;
    usz read_bytes = 0;
    if (payload_size > 0 && out_str.data)
    {
        read_bytes = libc::fread(out_str.data, 1, payload_size, fp);
    }

    usz aligned = align_by_four(payload_size);
    if (aligned > read_bytes)
    {
        libc::fseek(fp, (CLong)(aligned - read_bytes), libc::SEEK_CUR);
    }
}

fn void read_imp_t(CFile fp, usz payload_size, Imp_T* out_imp)
{
    out_imp.count = 0;
    out_imp.entries = null;
    if (payload_size < 4)
    {
        usz aligned = align_by_four(payload_size);
        if (aligned > 0) libc::fseek(fp, (CLong)aligned, libc::SEEK_CUR);
        return;
    }

    if (libc::fread(&out_imp.count_buf[0], 1, 4, fp) != 4) return;
    out_imp.count = decode_big_endian(&out_imp.count_buf[0], 4);

    usz bytes_read = 4;
    if (out_imp.count > 0)
    {
        usz entries_bytes = out_imp.count * Import_Entry::size;
        out_imp.entries = (Import_Entry*)libc::malloc(entries_bytes);
        if (out_imp.entries)
        {
            usz got = libc::fread(out_imp.entries, 1, entries_bytes, fp);
            bytes_read += got;
        }
    }

    usz aligned = align_by_four(payload_size);
    if (aligned > bytes_read)
    {
        libc::fseek(fp, (CLong)(aligned - bytes_read), libc::SEEK_CUR);
    }
}

fn bool chunk_name_eq(Byte[4] name, String expected)
{
    if (expected.len != 4) return false;
    return name[0] == expected[0] &&
           name[1] == expected[1] &&
           name[2] == expected[2] &&
           name[3] == expected[3];
}

fn int main()
{
    CFile fp = libc::fopen("hello.beam", "rb");
    if (!fp)
    {
        io::printn("Failed to open file");
        return 1;
    }
    defer libc::fclose(fp);

    File_Header f_header = {};
    if (libc::fread(&f_header, File_Header::size, 1, fp) != 1)
    {
        io::printn("Failed to read file header");
        return 1;
    }

    Block_Header atu8_header = {};
    Atom_Body atom_body = {};
    if (libc::fread(&atu8_header, Block_Header::size, 1, fp) != 1)
    {
        io::printn("Failed to read AtU8 header");
        return 1;
    }

    int total_read = 4;
    usz num_atoms = decode_big_endian(&atu8_header.num_of_atoms_buf[0], Word::size);

    for (usz i = 0; i < num_atoms; i++)
    {
        Byte name_len_byte = 0;
        if (libc::fread(&name_len_byte, 1, 1, fp) != 1) break;
        total_read += 1;

        usz name_len = (usz)name_len_byte;
        if (i < 32 && name_len <= 32)
        {
            if (name_len > 0 && libc::fread(&atom_body.name[i][0], 1, name_len, fp) != name_len) break;
        }
        else if (name_len > 0)
        {
            libc::fseek(fp, (CLong)name_len, libc::SEEK_CUR);
        }

        total_read += (int)name_len;
    }

    usz raw_size = decode_big_endian(&atu8_header.size_buf[0], Word::size);
    usz chunk_size = align_by_four(raw_size);
    if (chunk_size > (usz)total_read)
    {
        usz remaining = chunk_size - (usz)total_read;
        libc::fseek(fp, (CLong)remaining, libc::SEEK_CUR);
    }

    Chunk_Header header = {};
    if (libc::fread(&header, Chunk_Header::size, 1, fp) != 1)
    {
        io::printn("Failed to read next chunk header");
        return 1;
    }

    Code_Subheader code_sub = {};
    if (libc::fread(&code_sub, Code_Subheader::size, 1, fp) != 1)
    {
        io::printn("Failed to read Code subheader");
        return 1;
    }

    usz code_size = decode_big_endian(&header.size_buf[0], Word::size);
    usz aligned_code = align_by_four(code_size);
    usz sub_size = decode_big_endian(&code_sub.sub_size[0], Word::size);
    usz bytecode_size = aligned_code - sub_size;

    io::printfn("%d", aligned_code);
    io::printfn("%d", sub_size);
    io::printfn("%d", bytecode_size);

    // Skip the rest of the Code chunk payload (sub_size was already read)
    if (aligned_code > 4)
    {
        libc::fseek(fp, (CLong)(aligned_code - 4), libc::SEEK_CUR);
    }

    Str_T str_t = {};
    Imp_T imp_t = {};
    defer if (str_t.data) libc::free(str_t.data);
    defer if (imp_t.entries) libc::free(imp_t.entries);

    while (true)
    {
        Chunk_Header next = {};
        if (libc::fread(&next, Chunk_Header::size, 1, fp) != 1) break;

        usz payload_size = decode_big_endian(&next.size_buf[0], Word::size);
        if (chunk_name_eq(next.name, "StrT"))
        {
            read_str_t(fp, payload_size, &str_t);
        }
        else if (chunk_name_eq(next.name, "ImpT"))
        {
            read_imp_t(fp, payload_size, &imp_t);
        }
        else
        {
            usz aligned_next = align_by_four(payload_size);
            if (aligned_next > 0)
            {
                libc::fseek(fp, (CLong)aligned_next, libc::SEEK_CUR);
            }
        }
    }

    return 0;
}