@echo off
chcp 65001 >nul
title Ollama IPEX Server (Intel Arc 140V - 64K Ready)

cd /d "C:\AI_IPEX\Ollama\portable"
set PATH=C:\AI_IPEX\Ollama\portable;%PATH%
set OLLAMA_EXE=C:\AI_IPEX\Ollama\portable\ollama.exe

REM IPEX-LLM & Intel Arc 140V Donanim Ayarlari
set OLLAMA_NUM_GPU=999
set OLLAMA_INTEL_GPU=true
set ONEAPI_DEVICE_SELECTOR=level_zero:0
set ZES_ENABLE_SYSMAN=1
set SYCL_CACHE_PERSISTENT=1
set SYCL_PI_LEVEL_ZERO_USE_IMMEDIATE_COMMANDLISTS=1

REM 64K Baglam ve Bellek Optimizasyonu
set IPEX_LLM_NUM_CTX=65536
set OLLAMA_CONTEXT_LENGTH=65536
set OLLAMA_KV_CACHE_TYPE=q8_0
set OLLAMA_FLASH_ATTENTION=true

REM Ag ve Oturum Yonetimi
set no_proxy=localhost,127.0.0.1
set NO_PROXY=localhost,127.0.0.1
set OLLAMA_HOST=127.0.0.1:11434
set OLLAMA_ORIGINS=*
set OLLAMA_NUM_PARALLEL=1
set OLLAMA_KEEP_ALIVE=24h
set OLLAMA_MAX_LOADED_MODELS=1

echo Ollama IPEX (64K Ready) baslatiliyor: %OLLAMA_EXE%
"%OLLAMA_EXE%" serve

