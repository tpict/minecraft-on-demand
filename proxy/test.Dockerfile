FROM ubuntu:24.04
RUN apt-get update && apt-get install -y python3 python3-boto3 socat ca-certificates
COPY dist/lazymc /usr/local/bin/lazymc
COPY wrapper.py lazymc.toml.tftpl smoke.py /test/
WORKDIR /test
CMD ["python3", "smoke.py"]
