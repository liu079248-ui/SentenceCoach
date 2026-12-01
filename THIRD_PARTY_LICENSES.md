# SentenceCoach 第三方许可与依赖说明

SentenceCoach 主体代码基于 [MIT License](LICENSE) 开源发布。以下列出了应用所依赖或引导用户加载的第三方组件许可信息。

## llama.cpp

SentenceCoach 通过 `CLlamaBridge` 动态加载并调用 [llama.cpp](https://github.com/ggml-org/llama.cpp) 在本地运行 GGUF 模型（打包后位于 `Contents/Frameworks/llama.framework`）。以下为其 MIT 许可：

```text
MIT License

Copyright (c) 2023-2026 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## 本地大模型权重（GGUF）

应用安装包本身不包含大模型权重文件。用户通过应用内模型下载器或手动导入获得的 `.gguf` 模型文件（例如 Qwen 系列权重）均遵守各自发布方与托管平台（Hugging Face 等）的原始许可协议。
