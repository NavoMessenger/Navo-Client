cmake_minimum_required(VERSION 3.22.1)
project(navo_ads_log_filter)

add_library(navo_ads_log_filter SHARED ads_log_filter.cpp)
find_library(log-lib log)
target_link_libraries(navo_ads_log_filter ${log-lib})
target_compile_features(navo_ads_log_filter PRIVATE cxx_std_17)
