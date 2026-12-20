cmake_minimum_required(VERSION 3.16)

# Ne construit que les composants réellement utilisés par main (build plus rapide)
set(COMPONENTS main)
set(PROJECT_VER "1.0.0")

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(teleink)
