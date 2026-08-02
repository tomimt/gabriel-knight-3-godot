#include <cstdint>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#include "minilzo.h"

static bool read_u32(std::ifstream& input, std::uint32_t& value)
{
    std::uint8_t bytes[4]{};
    input.read(reinterpret_cast<char*>(bytes), sizeof(bytes));
    if(!input) { return false; }
    value = static_cast<std::uint32_t>(bytes[0]) |
            (static_cast<std::uint32_t>(bytes[1]) << 8) |
            (static_cast<std::uint32_t>(bytes[2]) << 16) |
            (static_cast<std::uint32_t>(bytes[3]) << 24);
    return true;
}

int main(int argc, char** argv)
{
    if(argc != 5)
    {
        std::cerr << "Usage: gk3_lzo_extract <archive> <offset> <compressed_size> <output>\n";
        return 2;
    }

    const std::string archivePath = argv[1];
    const auto offset = static_cast<std::uint64_t>(std::stoull(argv[2]));
    const auto compressedSize = static_cast<std::size_t>(std::stoull(argv[3]));
    const std::string outputPath = argv[4];

    std::ifstream input(archivePath, std::ios::binary);
    if(!input) { return 3; }
    input.seekg(static_cast<std::streamoff>(offset), std::ios::beg);

    std::uint32_t decompressedSize = 0;
    if(!read_u32(input, decompressedSize)) { return 4; }
    std::uint32_t unusedSize = 0;
    if(!read_u32(input, unusedSize)) { return 5; }
    (void)unusedSize;

    std::vector<std::uint8_t> compressed(compressedSize);
    input.read(reinterpret_cast<char*>(compressed.data()), static_cast<std::streamsize>(compressed.size()));
    if(!input) { return 6; }

    if(lzo_init() != LZO_E_OK) { return 7; }
    std::vector<std::uint8_t> decompressed(decompressedSize);
    lzo_uint actualSize = static_cast<lzo_uint>(decompressed.size());
    const int result = lzo1x_decompress(
        compressed.data(), static_cast<lzo_uint>(compressed.size()),
        decompressed.data(), &actualSize, nullptr);
    if(result != LZO_E_OK && result != LZO_E_INPUT_NOT_CONSUMED) { return 8; }

    std::ofstream output(outputPath, std::ios::binary | std::ios::trunc);
    if(!output) { return 9; }
    output.write(reinterpret_cast<const char*>(decompressed.data()), static_cast<std::streamsize>(actualSize));
    return output ? 0 : 10;
}