#include <cstdlib>
#include <filesystem>
#include <iostream>
#include <string>

namespace
{
std::string Quote(const std::string& value)
{
    std::string result = "\"";
    for(char c : value)
    {
        if(c == '\"')
        {
            result += '\\';
        }
        result += c;
    }
    result += "\"";
    return result;
}
} // namespace

int main(int argc, char** argv)
{
    if(argc < 3)
    {
        std::cerr << "Usage: gk3_bink_to_ogv <input.bik> <output.ogv> [ffmpeg_path]" << std::endl;
        return 2;
    }

    std::filesystem::path inputPath = argv[1];
    std::filesystem::path outputPath = argv[2];
    std::string ffmpegExe = (argc >= 4) ? argv[3] : "ffmpeg";

    if(!std::filesystem::exists(inputPath))
    {
        std::cerr << "Input file does not exist: " << inputPath.string() << std::endl;
        return 3;
    }

    std::error_code ec;
    std::filesystem::create_directories(outputPath.parent_path(), ec);

    std::string command =
        Quote(ffmpegExe) +
        " -y -i " + Quote(inputPath.string()) +
        " -c:v libtheora -q:v 7 -c:a libvorbis -q:a 5 " +
        Quote(outputPath.string());

    std::cout << "Executing: " << command << std::endl;
    int result = std::system(command.c_str());
    if(result != 0)
    {
        std::cerr << "ffmpeg exited with code " << result << std::endl;
        return result;
    }

    if(!std::filesystem::exists(outputPath))
    {
        std::cerr << "Expected output file was not created: " << outputPath.string() << std::endl;
        return 4;
    }

    std::cout << "Converted " << inputPath.string() << " -> " << outputPath.string() << std::endl;
    return 0;
}
