import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  vus: 10000,
  duration: '5m',
};

export default function () {
    const res = http.get('http://app.dvdsilvatech.com.br');

    check(res, {
      'status é 200': (r) => r.status === 200,
    });
  
    sleep(1);
  }