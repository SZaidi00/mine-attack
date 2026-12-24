FROM python:3.13-alpine
COPY relay.py /relay.py
ENV BIND=0.0.0.0 PORT=8377 TRUST_PROXY=1
EXPOSE 8377
USER nobody
CMD ["python3", "/relay.py"]
