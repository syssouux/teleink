# cJSON 1.7.19 (licence MIT, Dave Gamble) embarqué pour ne dépendre d'aucun
# gestionnaire de composants : depuis ESP-IDF 6.0, cJSON n'est plus fourni d'office.
idf_component_register(SRCS "cJSON.c" INCLUDE_DIRS ".")
target_compile_options(${COMPONENT_LIB} PRIVATE -Wno-format -Wno-unused-variable)
