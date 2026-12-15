#include <string_view>

int runDisplay(bool test);

int main(int argc, char **argv) {
    const bool test = argc == 2 && std::string_view(argv[1]) == "--self-test";
    if (argc > 1 && !test) return 2;
    return runDisplay(test);
}
