docker build -t libghostty-esp32:latest . && docker run --rm -v $(pwd)/build:/app/build libghostty-esp32:latest
