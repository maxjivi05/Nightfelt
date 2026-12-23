#[compute]
#version 460

#extension GL_EXT_ray_query : require
#define HARDWARE
#include "trace_body.glslinc"
